//
//  FoodPhotoChatGPT.swift
//  xdrip
//
//  Food photo (fork extension): "Sign in with ChatGPT" as one more cloud service of the photo flow, so that a person
//  with a ChatGPT Plus or Pro subscription can use that plan instead of an API key.
//  Follows OpenAI's documented "ChatGPT plan usage" route for open-source and locally run apps
//  (developers.openai.com/siwc, "token-sharing-open-source"): OAuth authorization code flow with PKCE and dynamic
//  client registration (`client_id=dynamic_agent_client`), an HTTP loopback redirect on 127.0.0.1, then plain Responses
//  API requests (`store: false`, `stream: true`) with the access token as the bearer.
//  - Only ChatGPT is done this way. Anthropic and Google do not allow their subscriptions to be used by other apps, so
//    those services stay on the person's own API key.
//  - The redirect is served by a listener inside this app (the app stays on screen while the sign-in sheet is open) and the
//    page is shown in an SFSafariViewController. OpenAI describes this route for desktop tools; nothing says it works in
//    an iPhone app, and a Plus or Pro subscription is required.
//  - Tokens are kept as one JSON item in the Keychain of this phone (not in backups). The access token lasts an hour and
//    is refreshed shortly before it ends; refreshes are serialised because the refresh token rotates.
//  Never compiled and never tried against the real service.
//

import CryptoKit
import Foundation
import Network
import SafariServices
import Security
import SwiftUI
import UIKit

// MARK: - Constants

enum ChatGPTAuth {
    static let issuer = "https://auth.openai.com"
    static let authorizeURL = "https://auth.openai.com/api/accounts/authorize"
    static let tokenURL = "https://auth.openai.com/api/accounts/oauth/token"
    static let revocationURL = "https://auth.openai.com/api/accounts/oauth/revoke"
    static let jwksURL = "https://auth.openai.com/.well-known/jwks.json"
    static let resource = "https://api.openai.com/v1"
    static let responsesURL = "https://api.openai.com/v1/responses"
    static let modelsURL = "https://api.openai.com/v1/models"
    /// Where the person reviews the usage of the plan.
    static let usageSettingsURL = "https://chatgpt.com/settings/usage"

    /// First sign-in of an app: no client yet, so OpenAI is asked to register one.
    static let registrationClientID = "dynamic_agent_client"
    static let scopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
    /// Without this scope a valid ID token still does not allow the plan to be used.
    static let directScope = "chatgpt.tokens.use.direct"

    static let callbackPath = "/auth/callback"
    /// The port OpenAI's examples use; another free port is taken when it is busy (only the port may vary).
    static let preferredPort: UInt16 = 1455
    static let signInTimeout: TimeInterval = 300

    /// Used when the person has not chosen a model; the list read from the account (Choose from the list) is better.
    static let defaultModel = "gpt-6.2-sol"
}

/// An account that signed in on this phone: its verified identity and the client OpenAI issued for it. OpenAI binds an issued
/// client to the user and workspace that authorised it, so a client is only ever used again for the same account.
struct ChatGPTSavedAccount: Codable, Equatable {
    var subject: String
    var email: String?
    var clientID: String
}

/// The saved accounts, newest first, one per verified identity (pure, so that it can be tested).
enum ChatGPTAccountRegistry {
    /// `account` goes first; an older entry of the same person, or one that holds the same client, is replaced.
    static func upserting(_ account: ChatGPTSavedAccount, into list: [ChatGPTSavedAccount], limit: Int = 5) -> [ChatGPTSavedAccount] {
        let others = list.filter { $0.subject != account.subject && $0.clientID != account.clientID }
        return Array(([account] + others).prefix(limit))
    }

    static func removing(clientID: String, from list: [ChatGPTSavedAccount]) -> [ChatGPTSavedAccount] {
        list.filter { $0.clientID != clientID }
    }

    /// A client that was issued for one account must not sign in another: the identity in the ID token has to be the saved one.
    static func identityMatches(_ saved: ChatGPTSavedAccount?, subject: String) -> Bool {
        guard let saved = saved else { return true }
        return saved.subject == subject
    }
}

/// The values that belong to this phone and are not secret: the host id OpenAI asks for and the accounts with the clients OpenAI
/// issued for them.
enum ChatGPTHost {
    static let hostKey = "foodPhotoChatGPTHostID"
    static let accountsKey = "foodPhotoChatGPTAccounts"
    static let welcomeKey = "foodPhotoChatGPTWelcomeShown"

    /// `urn:uuid:` and a random UUID, made once and kept, so that signing in again does not look like a new host.
    static func hostID(defaults: UserDefaults = .standard) -> String {
        if let stored = defaults.string(forKey: hostKey), stored.hasPrefix("urn:uuid:") { return stored }
        let made = "urn:uuid:" + UUID().uuidString.lowercased()
        defaults.set(made, forKey: hostKey)
        return made
    }

    static func accounts(defaults: UserDefaults = .standard) -> [ChatGPTSavedAccount] {
        guard let data = defaults.data(forKey: accountsKey),
              let list = try? JSONDecoder().decode([ChatGPTSavedAccount].self, from: data) else { return [] }
        return list.filter { !$0.subject.isEmpty && !$0.clientID.isEmpty }
    }

    /// The account that signed in last: the one "Sign in as" offers.
    static func lastAccount(defaults: UserDefaults = .standard) -> ChatGPTSavedAccount? {
        accounts(defaults: defaults).first
    }

    static func remember(_ account: ChatGPTSavedAccount, defaults: UserDefaults = .standard) {
        store(ChatGPTAccountRegistry.upserting(account, into: accounts(defaults: defaults)), defaults: defaults)
    }

    static func forget(clientID: String, defaults: UserDefaults = .standard) {
        store(ChatGPTAccountRegistry.removing(clientID: clientID, from: accounts(defaults: defaults)), defaults: defaults)
    }

    private static func store(_ list: [ChatGPTSavedAccount], defaults: UserDefaults) {
        if list.isEmpty {
            defaults.removeObject(forKey: accountsKey)
        } else if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: accountsKey)
        }
    }
}

// MARK: - PKCE and the authorization address

enum ChatGPTBase64URL {
    static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ text: String) -> Data? {
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        return Data(base64Encoded: base64)
    }
}

enum ChatGPTPKCE {
    /// RFC 7636 `S256`: the unpadded base64url of the SHA-256 of the verifier.
    static func challenge(for verifier: String) -> String {
        ChatGPTBase64URL.encode(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// A random base64url text. 32 bytes make 43 characters, the shortest verifier RFC 7636 allows.
    static func randomString(byteCount: Int = 32) -> String {
        ChatGPTBase64URL.encode(Data((0 ..< byteCount).map { _ in UInt8.random(in: 0 ... 255) }))
    }
}

enum ChatGPTAuthorizeURL {
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// Percent-encodes everything except the RFC 3986 unreserved characters.
    static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    /// `agent_name_hint` goes only with the first registration. The loopback address must be the same in the code exchange.
    static func make(clientID: String, isRegistration: Bool, agentName: String, hostID: String, redirectURI: String,
                     state: String, nonce: String, codeChallenge: String) -> URL? {
        var items: [(String, String)] = [
            ("response_type", "code"),
            ("client_id", clientID),
            ("redirect_uri", redirectURI),
            ("scope", ChatGPTAuth.scopes),
            ("resource", ChatGPTAuth.resource),
            ("state", state),
            ("nonce", nonce),
            ("code_challenge", codeChallenge),
            ("code_challenge_method", "S256"),
            ("ext_agent_host_id", hostID)
        ]
        if isRegistration { items.append(("agent_name_hint", agentName)) }
        let query = items.map { $0.0 + "=" + encode($0.1) }.joined(separator: "&")
        return URL(string: ChatGPTAuth.authorizeURL + "?" + query)
    }
}

// MARK: - What the browser sends back to the loopback address

struct ChatGPTCallback: Equatable {
    var code: String?
    var state: String?
    var scope: String?
    var clientID: String?
    var error: String?
    var errorDescription: String?
}

enum ChatGPTLoopbackRequest {
    enum Parsed: Equatable {
        case callback(ChatGPTCallback)
        /// Another path or method (the browser asking for an icon): answered with 404 and not the end of the sign-in.
        case other
    }

    /// Reads the request line of an HTTP request. Nil while the first line has not arrived completely.
    static func parse(_ text: String) -> Parsed? {
        guard let lineEnd = text.range(of: "\r\n") ?? text.range(of: "\n") else { return nil }
        let line = text[..<lineEnd.lowerBound]
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[0] == "GET" else { return .other }
        let pieces = String(parts[1]).split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        guard let path = pieces.first, String(path) == ChatGPTAuth.callbackPath else { return .other }
        var values: [String: String] = [:]
        if pieces.count == 2 {
            for pair in pieces[1].split(separator: "&") {
                let keyValue = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard let rawKey = keyValue.first else { continue }
                let rawValue = keyValue.count == 2 ? String(keyValue[1]) : ""
                let key = decoded(String(rawKey))
                if values[key] == nil { values[key] = decoded(rawValue) }
            }
        }
        return .callback(ChatGPTCallback(code: values["code"], state: values["state"], scope: values["scope"], clientID: values["client_id"],
                                         error: values["error"], errorDescription: values["error_description"]))
    }

    private static func decoded(_ text: String) -> String {
        let spaced = text.replacingOccurrences(of: "+", with: " ")
        return spaced.removingPercentEncoding ?? spaced
    }
}

// MARK: - Tokens

struct ChatGPTTokenSet: Equatable {
    var accessToken: String
    var refreshToken: String?
    var idToken: String?
    var expiresIn: TimeInterval
    var scopes: [String]
}

enum ChatGPTTokenParser {
    /// The answer of the token endpoint. An access token that lasts an hour is assumed when `expires_in` is missing.
    static func parse(_ data: Data) -> ChatGPTTokenSet? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let access = object["access_token"] as? String, !access.isEmpty else { return nil }
        let expires = (object["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        let scope = (object["scope"] as? String) ?? ""
        return ChatGPTTokenSet(accessToken: access, refreshToken: object["refresh_token"] as? String, idToken: object["id_token"] as? String,
                               expiresIn: expires > 0 ? expires : 3600,
                               scopes: scope.split(separator: " ").map(String.init))
    }

    /// `{"error": "invalid_grant", "error_description": "…"}`, or the nested form `{"error": {"code": "…", "message": "…"}}`.
    static func oauthError(_ data: Data) -> (code: String, description: String?)? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        if let code = object["error"] as? String, !code.isEmpty {
            return (code, object["error_description"] as? String)
        }
        if let nested = object["error"] as? [String: Any], let code = (nested["code"] as? String) ?? (nested["type"] as? String), !code.isEmpty {
            return (code, nested["message"] as? String)
        }
        return nil
    }
}

enum ChatGPTRefreshPolicy {
    private static let terminal: Set<String> = ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
                                                "refresh_token_invalidated", "refresh_token_reused"]

    /// A refresh that fails like this will never work: the person has to sign in again. A network error or a 5xx must keep
    /// the tokens, because the next try may work.
    static func isTerminal(status: Int, code: String?) -> Bool {
        guard (400 ..< 500).contains(status), let code = code else { return false }
        return terminal.contains(code)
    }
}

/// What is kept between launches, as one JSON text in the Keychain.
struct ChatGPTSession: Codable, Equatable {
    var clientID: String
    var hostID: String
    var subject: String
    var email: String?
    var accessToken: String
    var refreshToken: String
    var idToken: String?
    var expiresAt: Date
    var scopes: [String]
    var savedAt: Date

    var hasPlanPermission: Bool { scopes.contains(ChatGPTAuth.directScope) }

    /// True when the access token has two minutes or less left.
    func needsRefresh(now: Date, margin: TimeInterval = 120) -> Bool {
        expiresAt.timeIntervalSince(now) <= margin
    }

    func encoded() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func decode(_ text: String) -> ChatGPTSession? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let data = text.data(using: .utf8) else { return nil }
        return try? decoder.decode(ChatGPTSession.self, from: data)
    }
}

// MARK: - The ID token

struct ChatGPTJWT {
    let header: [String: Any]
    let claims: [String: Any]
    /// `header.payload` as sent: what the signature covers.
    let signingInput: Data
    let signature: Data

    static func parse(_ token: String) -> ChatGPTJWT? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let headerData = ChatGPTBase64URL.decode(parts[0]), let claimsData = ChatGPTBase64URL.decode(parts[1]),
              let signature = ChatGPTBase64URL.decode(parts[2]),
              let header = (try? JSONSerialization.jsonObject(with: headerData)) as? [String: Any],
              let claims = (try? JSONSerialization.jsonObject(with: claimsData)) as? [String: Any] else { return nil }
        return ChatGPTJWT(header: header, claims: claims, signingInput: Data((parts[0] + "." + parts[1]).utf8), signature: signature)
    }
}

struct ChatGPTIdentity: Equatable {
    var subject: String
    var email: String?
}

enum ChatGPTIDTokenFailure: Error, Equatable {
    case algorithm
    case issuer
    case audience
    case expired
    case nonce
    case subject
}

enum ChatGPTIDToken {
    /// The checks that need no key: RS256, issuer, audience (the client OpenAI issued), expiry, the nonce of this attempt, and
    /// a subject, which is the identity of the account.
    static func validate(_ jwt: ChatGPTJWT, clientID: String, nonce: String?, now: Date) -> Result<ChatGPTIdentity, ChatGPTIDTokenFailure> {
        guard (jwt.header["alg"] as? String) == "RS256" else { return .failure(.algorithm) }
        guard (jwt.claims["iss"] as? String) == ChatGPTAuth.issuer else { return .failure(.issuer) }
        let audienceMatches: Bool
        if let single = jwt.claims["aud"] as? String {
            audienceMatches = single == clientID
        } else if let list = jwt.claims["aud"] as? [String] {
            audienceMatches = list.contains(clientID)
        } else {
            audienceMatches = false
        }
        guard audienceMatches else { return .failure(.audience) }
        guard let expiry = (jwt.claims["exp"] as? NSNumber)?.doubleValue, expiry > now.timeIntervalSince1970 else { return .failure(.expired) }
        if let nonce = nonce, (jwt.claims["nonce"] as? String) != nonce { return .failure(.nonce) }
        guard let subject = jwt.claims["sub"] as? String, !subject.isEmpty else { return .failure(.subject) }
        return .success(ChatGPTIdentity(subject: subject, email: jwt.claims["email"] as? String))
    }
}

/// RS256 with Security's own RSA: the key arrives as modulus and exponent (a JWK) and is made into a PKCS#1 public key.
enum ChatGPTRSA {
    static func derLength(_ count: Int) -> [UInt8] {
        if count < 128 { return [UInt8(count)] }
        var bytes: [UInt8] = []
        var rest = count
        while rest > 0 {
            bytes.insert(UInt8(rest & 0xff), at: 0)
            rest >>= 8
        }
        var result: [UInt8] = [0x80 | UInt8(bytes.count)]
        result.append(contentsOf: bytes)
        return result
    }

    /// A positive INTEGER: leading zeros dropped, one zero added when the top bit is set.
    static func derInteger(_ bytes: Data) -> [UInt8] {
        var value = Array(bytes)
        while value.count > 1, value.first == 0 { value.removeFirst() }
        if (value.first ?? 0) & 0x80 != 0 { value.insert(0, at: 0) }
        var result: [UInt8] = [0x02]
        result.append(contentsOf: derLength(value.count))
        result.append(contentsOf: value)
        return result
    }

    /// `RSAPublicKey ::= SEQUENCE { modulus INTEGER, publicExponent INTEGER }`.
    static func publicKeyDER(modulus: Data, exponent: Data) -> Data {
        var body: [UInt8] = derInteger(modulus)
        body.append(contentsOf: derInteger(exponent))
        var result: [UInt8] = [0x30]
        result.append(contentsOf: derLength(body.count))
        result.append(contentsOf: body)
        return Data(result)
    }

    static func verify(_ jwt: ChatGPTJWT, modulus: Data, exponent: Data) -> Bool {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(publicKeyDER(modulus: modulus, exponent: exponent) as CFData, attributes as CFDictionary, &error) else { return false }
        return SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, jwt.signingInput as CFData, jwt.signature as CFData, &error)
    }
}

enum ChatGPTSignatureCheck: Equatable {
    case verified
    /// No key to check it with (the key list could not be read, or has no key of that name).
    case unverifiable
    /// A key was found and the signature does not match it.
    case invalid
}

struct ChatGPTJWKS {
    struct Key {
        var kid: String?
        var modulus: Data
        var exponent: Data
    }

    var keys: [Key]

    static func parse(_ data: Data) -> ChatGPTJWKS? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let list = object["keys"] as? [[String: Any]] else { return nil }
        let keys = list.compactMap { entry -> Key? in
            guard (entry["kty"] as? String) == "RSA", let n = (entry["n"] as? String).flatMap(ChatGPTBase64URL.decode),
                  let e = (entry["e"] as? String).flatMap(ChatGPTBase64URL.decode) else { return nil }
            return Key(kid: entry["kid"] as? String, modulus: n, exponent: e)
        }
        return keys.isEmpty ? nil : ChatGPTJWKS(keys: keys)
    }

    func key(for kid: String?) -> Key? {
        if let kid = kid { return keys.first { $0.kid == kid } }
        return keys.count == 1 ? keys.first : nil
    }

    /// The ID token comes straight from OpenAI's token endpoint over TLS, which OpenID Connect accepts as proof of its origin
    /// (Core 3.1.3.7), so a token whose key cannot be found is accepted; one that fails against its key is not.
    static func check(_ jwt: ChatGPTJWT, with jwks: ChatGPTJWKS?) -> ChatGPTSignatureCheck {
        guard let jwks = jwks, let key = jwks.key(for: jwt.header["kid"] as? String) else { return .unverifiable }
        return ChatGPTRSA.verify(jwt, modulus: key.modulus, exponent: key.exponent) ? .verified : .invalid
    }
}

// MARK: - What went wrong, in words

/// The failures of a request made with the plan, from the error codes OpenAI documents ("Errors and recovery").
enum ChatGPTProblem: Equatable {
    case signedOut
    case signInAgain
    case notEligible
    case planUsageOff
    case usageLimit
    case temporarilyUnavailable
    case restricted(String?)
    case unsupported(String?)
    /// The stream ended with a failure event.
    case streamFailed(String?)
    case other(status: Int, code: String?)

    /// `code` is the error code of the body (`subscription_sharing_…`), `status` the HTTP status, 0 inside a stream.
    static func map(status: Int, code: String?, param: String?, message: String?) -> ChatGPTProblem {
        switch code ?? "" {
        case "subscription_sharing_user_not_eligible":
            return .notEligible
        case "subscription_sharing_usage_limit_exceeded":
            return .usageLimit
        case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable":
            return .temporarilyUnavailable
        case "subscription_sharing_unsupported_capability":
            return .unsupported(param)
        case "subscription_sharing_invalid_user":
            return .signInAgain
        case "subscription_sharing_route_not_supported", "chatpass_v2_scope_not_authorized", "chatpass_v2_invalid_authorization_context":
            return .restricted(message)
        default:
            break
        }
        switch status {
        case 0: return .streamFailed(message ?? code)
        case 401: return .signInAgain
        case 403: return .restricted(message)
        case 429: return .usageLimit
        case 503: return .temporarilyUnavailable
        default: return .other(status: status, code: code)
        }
    }

    var text: String {
        switch self {
        case .signedOut:
            return ExperimentalTexts.text("foodPhoto.chatGPT.error.signedOut", "You are not signed in with ChatGPT. Sign in in Settings > Experimental features > Food photo.")
        case .signInAgain:
            return ExperimentalTexts.text("foodPhoto.chatGPT.error.signInAgain", "ChatGPT no longer accepts this sign-in. Sign in again in Settings > Experimental features > Food photo.")
        case .notEligible:
            return ExperimentalTexts.text("foodPhoto.chatGPT.error.notEligible", "ChatGPT does not let this account use its plan here. A ChatGPT Plus or Pro subscription is needed, and your workspace must allow it.")
        case .planUsageOff:
            return ExperimentalTexts.text("foodPhoto.chatGPT.error.planUsageOff", "ChatGPT did not allow the use of your plan. Sign in again and approve it.")
        case .usageLimit:
            return ExperimentalTexts.text("foodPhoto.chatGPT.error.usageLimit", "The usage limit of your ChatGPT plan is reached. Review it in ChatGPT, Settings > Usage (chatgpt.com/settings/usage).")
        case .temporarilyUnavailable:
            return ExperimentalTexts.text("foodPhoto.chatGPT.error.unavailable", "ChatGPT plan usage is temporarily unavailable. Try again in a few minutes.")
        case let .restricted(message):
            guard let message = message, !message.isEmpty else {
                return ExperimentalTexts.text("foodPhoto.chatGPT.error.restricted", "ChatGPT refused the request, for example because of your region or your workspace's rules.")
            }
            return String(format: ExperimentalTexts.text("foodPhoto.chatGPT.error.restrictedWith", "ChatGPT refused the request: %@"), message)
        case .unsupported:
            return ExperimentalTexts.text("foodPhoto.chatGPT.error.unsupported", "ChatGPT cannot take this request with the chosen model. Choose another model in the list.")
        case let .streamFailed(reason):
            return String(format: ExperimentalTexts.text("foodPhoto.chatGPT.error.stream", "ChatGPT could not finish the answer: %@"), reason ?? "-")
        case let .other(status, code):
            return String(format: ExperimentalTexts.text("foodPhoto.chatGPT.error.other", "ChatGPT answered with an error (HTTP %d, %@)."), Int32(status), code ?? "-")
        }
    }
}

enum ChatGPTSignInError: Error, Equatable, LocalizedError {
    case cancelled
    case timedOut
    case denied
    case listener
    case cannotOpenBrowser
    case mismatch
    case missingCode
    case registrationMissing
    case exchangeFailed(String?)
    case network(String)
    case identity
    case planUsageOff
    case saveFailed
    case otherAccount

    var errorDescription: String? {
        switch self {
        case .cancelled:
            return ExperimentalTexts.text("foodPhoto.chatGPT.signInError.cancelled", "The sign-in was cancelled.")
        case .timedOut:
            return ExperimentalTexts.text("foodPhoto.chatGPT.signInError.timedOut", "The sign-in took too long. Try again.")
        case .denied:
            return ExperimentalTexts.text("foodPhoto.chatGPT.signInError.denied", "ChatGPT sign-in was declined.")
        case .listener:
            return ExperimentalTexts.text("foodPhoto.chatGPT.signInError.listener", "The app could not open the local address that ChatGPT sends its answer to.")
        case .cannotOpenBrowser:
            return ExperimentalTexts.text("foodPhoto.chatGPT.signInError.browser", "The sign-in page could not be opened.")
        case .mismatch:
            return ExperimentalTexts.text("foodPhoto.chatGPT.signInError.mismatch", "The sign-in answer did not belong to this request. Try again.")
        case .missingCode:
            return ExperimentalTexts.text("foodPhoto.chatGPT.signInError.missingCode", "The sign-in answer had no code. Try again.")
        case .registrationMissing:
            return ExperimentalTexts.text("foodPhoto.chatGPT.signInError.registration", "ChatGPT did not register this app. Try again.")
        case let .exchangeFailed(code):
            return String(format: ExperimentalTexts.text("foodPhoto.chatGPT.signInError.exchange", "ChatGPT did not accept the sign-in (%@). Try again."), code ?? "-")
        case let .network(text):
            return String(format: ExperimentalTexts.text("foodPhoto.chatGPT.signInError.network", "ChatGPT could not be reached: %@"), text)
        case .identity:
            return ExperimentalTexts.text("foodPhoto.chatGPT.signInError.identity", "The identity that ChatGPT sent could not be verified.")
        case .planUsageOff:
            return ChatGPTProblem.planUsageOff.text
        case .saveFailed:
            return ExperimentalTexts.text("foodPhoto.chatGPT.signInError.save", "The sign-in could not be saved on this phone.")
        case .otherAccount:
            return ExperimentalTexts.text("foodPhoto.chatGPT.signInError.otherAccount", "That is not the account this sign-in was saved for. To use another ChatGPT account, use the button for a different account.")
        }
    }
}

// MARK: - Requests and the stream of the answer

enum ChatGPTRequest {
    /// Instructions as `instructions`, one user message with the photo as a data URL. No temperature, token limit, schema or
    /// stored conversation: the plan route rejects or ignores them.
    static func body(model: String, jpeg: Data, input: FoodPhotoEngineInput) -> Data? {
        let body: [String: Any] = [
            "model": model,
            "instructions": FoodPhotoPrompt.cloudSystem,
            "store": false,
            "stream": true,
            "input": [[
                "role": "user",
                "content": [
                    ["type": "input_text", "text": FoodPhotoPrompt.cloudUser(input)],
                    ["type": "input_image", "image_url": FoodPhotoOpenAICodec.dataURL(jpeg)]
                ]
            ]]
        ]
        return try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    static func request(accessToken: String, body: Data) -> URLRequest {
        var request = URLRequest(url: URL(string: ChatGPTAuth.responsesURL)!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("text/event-stream", forHTTPHeaderField: "accept")
        request.setValue("Bearer " + accessToken, forHTTPHeaderField: "authorization")
        return request
    }

    static func modelsRequest(accessToken: String) -> URLRequest {
        var request = URLRequest(url: URL(string: ChatGPTAuth.modelsURL)!)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue("Bearer " + accessToken, forHTTPHeaderField: "authorization")
        return request
    }
}

enum ChatGPTErrorBody {
    /// `{"error": {"code": "…", "message": "…", "param": "…"}}`, or the same fields at the top.
    static func parse(_ data: Data) -> (code: String?, message: String?, param: String?) {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return (nil, nil, nil) }
        let error = (object["error"] as? [String: Any]) ?? object
        return ((error["code"] as? String) ?? (error["type"] as? String), error["message"] as? String, error["param"] as? String)
    }

    static func problem(status: Int, data: Data) -> ChatGPTProblem {
        let body = parse(data)
        return ChatGPTProblem.map(status: status, code: body.code, param: body.param, message: body.message)
    }
}

/// Reads the server-sent events of a streamed Responses request line by line. Only the `data:` lines matter (each holds
/// one JSON object with its own `type`), so blank lines, which `URLSession.AsyncBytes.lines` drops, are not needed.
struct ChatGPTStreamReader {
    enum Ending: Equatable {
        case completed
        case failed(code: String?, message: String?)
        case incomplete(reason: String?)
    }

    private(set) var text = ""
    private var finalText: String?
    private(set) var refused = false
    private(set) var ending: Ending?

    /// Returns true when the stream has reached its end.
    mutating func consume(line raw: String) -> Bool {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix("data:") else { return ending != nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty, payload != "[DONE]", let data = payload.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return ending != nil }
        switch object["type"] as? String {
        case "response.output_text.delta":
            if let delta = object["delta"] as? String { text += delta }
        case "response.output_text.done":
            if let done = object["text"] as? String { finalText = done }
        case "response.refusal.delta", "response.refusal.done":
            refused = true
        case "response.completed":
            ending = .completed
            if text.isEmpty, finalText == nil, let response = object["response"] as? [String: Any] {
                finalText = ChatGPTStreamReader.outputText(response)
            }
        case "response.failed":
            let error = (object["response"] as? [String: Any])?["error"] as? [String: Any]
            ending = .failed(code: error?["code"] as? String, message: error?["message"] as? String)
        case "response.incomplete":
            let details = (object["response"] as? [String: Any])?["incomplete_details"] as? [String: Any]
            ending = .incomplete(reason: details?["reason"] as? String)
        case "error":
            let nested = object["error"] as? [String: Any]
            ending = .failed(code: (object["code"] as? String) ?? (nested?["code"] as? String),
                             message: (object["message"] as? String) ?? (nested?["message"] as? String))
        default:
            break
        }
        return ending != nil
    }

    /// The answer, or what went wrong. A stream that stops before `response.completed` is a cut answer.
    func result() throws -> FoodPhotoGuessList {
        switch ending {
        case .completed:
            let answer = text.isEmpty ? (finalText ?? "") : text
            if let list = FoodPhotoCloudCodec.parseGuesses(from: answer) { return list }
            if refused { throw FoodPhotoEngineError.refused }
            throw FoodPhotoEngineError.invalidResponse
        case let .failed(code, message):
            throw FoodPhotoEngineError.chatGPT(ChatGPTProblem.map(status: 0, code: code, param: nil, message: message))
        case let .incomplete(reason):
            throw reason == "content_filter" ? FoodPhotoEngineError.refused : FoodPhotoEngineError.truncated
        case nil:
            throw refused ? FoodPhotoEngineError.refused : FoodPhotoEngineError.truncated
        }
    }

    private static func outputText(_ response: [String: Any]) -> String {
        var texts: [String] = []
        for item in (response["output"] as? [[String: Any]]) ?? [] where (item["type"] as? String) == "message" {
            for part in (item["content"] as? [[String: Any]]) ?? [] where (part["type"] as? String) == "output_text" {
                if let text = part["text"] as? String { texts.append(text) }
            }
        }
        return texts.joined(separator: "\n")
    }
}

/// The models the signed-in account can use: `{"models": [{"slug", "display_name", "visibility"}]}`, the ones listed for
/// the person (`visibility` "list"), in the order the server gives.
enum ChatGPTModelList {
    static func entries(_ data: Data) -> [FoodPhotoCloudModel] {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = (object["models"] ?? object["data"]) as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        var models: [FoodPhotoCloudModel] = []
        for entry in list {
            let visibility = entry["visibility"] as? String
            guard let slug = (entry["slug"] as? String) ?? (entry["id"] as? String), !slug.isEmpty,
                  visibility == nil || visibility == "list", seen.insert(slug).inserted else { continue }
            let name = (entry["display_name"] as? String) ?? ""
            models.append(FoodPhotoCloudModel(id: slug, name: name.isEmpty ? slug : name, isFree: false, seesPhotos: nil))
        }
        return models
    }
}

// MARK: - The account: tokens, refresh and sign-out

typealias ChatGPTTransport = (URLRequest) async throws -> (Data, Int)

enum ChatGPTHTTP {
    /// A form-encoded POST.
    static func form(url: String, fields: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "content-type")
        request.setValue("application/json", forHTTPHeaderField: "accept")
        request.httpBody = Data(fields.map { ChatGPTAuthorizeURL.encode($0.0) + "=" + ChatGPTAuthorizeURL.encode($0.1) }.joined(separator: "&").utf8)
        return request
    }

    static func liveTransport(session: URLSession = FoodPhotoCloudEngine.makeSession()) -> ChatGPTTransport {
        { request in
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }
}

/// The signed-in account of this phone. An actor, so that two requests that find the access token expired do not both
/// refresh: the refresh token rotates, and a second use of the old one would sign the person out.
actor ChatGPTAccount {
    static let shared = ChatGPTAccount()

    private let makeStore: () -> FoodPhotoKeyStoring
    private let transport: ChatGPTTransport
    private let now: () -> Date
    private var refreshing: Task<ChatGPTSession, Error>?
    /// Counts every sign-in and every sign-out. A refresh remembers the number it started under; when the number has changed
    /// by the time the answer comes back, the person signed out (or in again) meanwhile and the answer is dropped.
    private var generation = 0

    init(store: (() -> FoodPhotoKeyStoring)? = nil, transport: ChatGPTTransport? = nil, now: @escaping () -> Date = Date.init) {
        self.makeStore = store ?? { FoodPhotoServices.keyStore(for: .chatGPT) }
        self.transport = transport ?? ChatGPTHTTP.liveTransport()
        self.now = now
    }

    func session() -> ChatGPTSession? {
        guard let text = makeStore().apiKey() else { return nil }
        return ChatGPTSession.decode(text)
    }

    /// Keeps the session of a new sign-in. A refresh of an older session that is still on the wire is dropped when it returns.
    @discardableResult
    func save(_ session: ChatGPTSession) -> Bool {
        generation += 1
        return persist(session)
    }

    private func persist(_ session: ChatGPTSession) -> Bool {
        guard let text = session.encoded() else { return false }
        return makeStore().save(apiKey: text)
    }

    func clear() {
        generation += 1
        makeStore().deleteKey()
    }

    /// An access token that is good for at least two more minutes; refreshed when it is not, or when `forceRefresh` says the
    /// service refused the one in hand.
    func accessToken(forceRefresh: Bool = false) async throws -> String {
        guard let current = session() else { throw FoodPhotoEngineError.chatGPT(.signedOut) }
        guard current.hasPlanPermission else { throw FoodPhotoEngineError.chatGPT(.planUsageOff) }
        if !forceRefresh, !current.needsRefresh(now: now()) { return current.accessToken }
        return try await refreshed(current).accessToken
    }

    private func refreshed(_ current: ChatGPTSession) async throws -> ChatGPTSession {
        if let task = refreshing { return try await task.value }
        let started = generation
        let task = Task { try await self.performRefresh(current, generation: started) }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private func performRefresh(_ current: ChatGPTSession, generation started: Int) async throws -> ChatGPTSession {
        let request = ChatGPTHTTP.form(url: ChatGPTAuth.tokenURL, fields: [
            ("grant_type", "refresh_token"),
            ("refresh_token", current.refreshToken),
            ("client_id", current.clientID),
            ("resource", ChatGPTAuth.resource)
        ])
        let result: (Data, Int)
        do {
            result = try await transport(request)
        } catch {
            throw FoodPhotoEngineError.network(error.localizedDescription)
        }
        // The person signed out, or signed in again, while this was on the wire: the answer belongs to a session that is gone, so
        // it is not saved (nor may it clear the new one). The refresh token it carries is revoked, or a sign-out would leave a
        // live one behind.
        guard generation == started else {
            if result.1 == 200, let tokens = ChatGPTTokenParser.parse(result.0), let rotated = tokens.refreshToken, !rotated.isEmpty {
                _ = await revoke(refreshToken: rotated, clientID: current.clientID)
            }
            throw FoodPhotoEngineError.chatGPT(.signedOut)
        }
        if result.1 == 200, let tokens = ChatGPTTokenParser.parse(result.0) {
            var updated = current
            updated.accessToken = tokens.accessToken
            if let rotated = tokens.refreshToken, !rotated.isEmpty { updated.refreshToken = rotated }
            if let identity = tokens.idToken { updated.idToken = identity }
            if !tokens.scopes.isEmpty { updated.scopes = tokens.scopes }
            updated.expiresAt = now().addingTimeInterval(tokens.expiresIn)
            updated.savedAt = now()
            _ = persist(updated)
            return updated
        }
        let error = ChatGPTTokenParser.oauthError(result.0)
        if ChatGPTRefreshPolicy.isTerminal(status: result.1, code: error?.code) {
            clear()
            throw FoodPhotoEngineError.chatGPT(.signInAgain)
        }
        if result.1 == 0 || result.1 >= 500 { throw FoodPhotoEngineError.chatGPT(.temporarilyUnavailable) }
        throw FoodPhotoEngineError.chatGPT(.other(status: result.1, code: error?.code))
    }

    /// Forgets the tokens and revokes the refresh token. Returns whether OpenAI confirmed the revocation (an empty 200); when it
    /// did not, the person is told to disconnect the app in ChatGPT's settings. The registered client is kept, so signing in
    /// again does not add another app to that list.
    func signOut() async -> Bool {
        guard let current = session() else {
            clear()
            return true
        }
        // The tokens go first, so that nothing that starts from now on can find them, and a refresh already on the wire is dropped
        // when it returns (see `performRefresh`) instead of putting the session back.
        clear()
        return await revoke(refreshToken: current.refreshToken, clientID: current.clientID)
    }

    private func revoke(refreshToken: String, clientID: String) async -> Bool {
        for attempt in 0 ..< 3 {
            let request = ChatGPTHTTP.form(url: ChatGPTAuth.revocationURL, fields: [
                ("token", refreshToken),
                ("token_type_hint", "refresh_token"),
                ("client_id", clientID)
            ])
            if let result = try? await transport(request) {
                if result.1 == 200 { return true }
                if result.1 < 500 { return false }
            }
            if attempt < 2 { try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 500_000_000) }
        }
        return false
    }
}

// MARK: - The sign-in flow

/// Hands the result of the sign-in to its one waiter, whichever of the loopback listener, the Safari sheet or the timer
/// finishes first.
final class ChatGPTCallbackWaiter {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<ChatGPTCallback, Error>?
    private var early: Result<ChatGPTCallback, Error>?
    private var finished = false

    func wait() async throws -> ChatGPTCallback {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if let early = early {
                lock.unlock()
                continuation.resume(with: early)
                return
            }
            self.continuation = continuation
            lock.unlock()
        }
    }

    func finish(_ result: Result<ChatGPTCallback, Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        if let waiting = continuation {
            continuation = nil
            lock.unlock()
            waiting.resume(with: result)
        } else {
            early = result
            lock.unlock()
        }
    }
}

/// Lets one of several callbacks go first.
final class ChatGPTOnce {
    private let lock = NSLock()
    private var taken = false

    func take() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if taken { return false }
        taken = true
        return true
    }
}

/// A listener on 127.0.0.1 that waits for the browser to arrive at the redirect address, answers it with a short page and
/// reports the query. It binds to the loopback address only.
final class ChatGPTLoopbackServer {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "ChatGPTLoopbackServer")
    private let onCallback: (ChatGPTCallback) -> Void

    init(onCallback: @escaping (ChatGPTCallback) -> Void) {
        self.onCallback = onCallback
    }

    /// Listens on `preferred`, or on any free port when that one is taken. Returns the port.
    func start(preferred: UInt16) async throws -> UInt16 {
        if let port = NWEndpoint.Port(rawValue: preferred), let used = try? await listen(on: port) { return used }
        return try await listen(on: .any)
    }

    private func listen(on port: NWEndpoint.Port) async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: port)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
        let once = ChatGPTOnce()
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready:
                    if once.take() { continuation.resume(returning: listener?.port?.rawValue ?? 0) }
                case let .failed(error):
                    if once.take() { continuation.resume(throwing: error) }
                    listener?.cancel()
                case .cancelled:
                    if once.take() { continuation.resume(throwing: ChatGPTSignInError.listener) }
                default:
                    break
                }
            }
            self.listener = listener
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, received: Data())
    }

    private func receive(on connection: NWConnection, received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self = self else {
                connection.cancel()
                return
            }
            var buffer = received
            if let data = data { buffer.append(data) }
            if let parsed = ChatGPTLoopbackRequest.parse(String(decoding: buffer, as: UTF8.self)) {
                switch parsed {
                case let .callback(callback):
                    self.respond(on: connection, status: "200 OK", body: ChatGPTLoopbackServer.page) { self.onCallback(callback) }
                case .other:
                    self.respond(on: connection, status: "404 Not Found", body: "") {}
                }
            } else if error != nil || isComplete || buffer.count > 16_384 {
                connection.cancel()
            } else {
                self.receive(on: connection, received: buffer)
            }
        }
    }

    private func respond(on connection: NWConnection, status: String, body: String, then: @escaping () -> Void) {
        let payload = Data(body.utf8)
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(payload.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + payload, completion: .contentProcessed { _ in
            connection.cancel()
            then()
        })
    }

    /// What the browser shows once it has been redirected. It says nothing about the outcome: the app checks the answer.
    static var page: String {
        let message = ExperimentalTexts.text("foodPhoto.chatGPT.returnPage", "You can go back to the app now.")
        return "<!doctype html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
            + "<title>\(ConstantsHomeView.applicationName)</title></head>"
            + "<body style=\"font-family:-apple-system,sans-serif;text-align:center;padding:64px 24px\"><p style=\"font-size:20px\">"
            + escaped(message) + "</p></body></html>"
    }

    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}

/// The sign-in page, in a Safari sheet over the app. The app stays on screen, so the listener keeps running.
final class ChatGPTSafariSheet: NSObject, SFSafariViewControllerDelegate {
    private let waiter: ChatGPTCallbackWaiter
    private var controller: SFSafariViewController?

    init(waiter: ChatGPTCallbackWaiter) {
        self.waiter = waiter
    }

    @MainActor
    func present(_ url: URL) -> Bool {
        guard let top = ChatGPTSafariSheet.topViewController() else { return false }
        let controller = SFSafariViewController(url: url)
        controller.delegate = self
        controller.dismissButtonStyle = .cancel
        top.present(controller, animated: true)
        self.controller = controller
        return true
    }

    @MainActor
    func dismiss() async {
        guard let controller = controller, controller.presentingViewController != nil else {
            self.controller = nil
            return
        }
        await withCheckedContinuation { continuation in
            controller.dismiss(animated: true) { continuation.resume() }
        }
        self.controller = nil
    }

    /// The person closed the sheet.
    func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        waiter.finish(.failure(ChatGPTSignInError.cancelled))
    }

    @MainActor
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.filter { $0.activationState == .foregroundActive }
        let window = scenes.flatMap { $0.windows }.first { $0.isKeyWindow } ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}

enum ChatGPTSignIn {
    /// Signs in: registers this app when `saved` is nil (a first sign-in, or another ChatGPT account: OpenAI binds an issued client
    /// to the account and workspace that authorised it), or reuses the client issued for the saved account; opens the sign-in
    /// page, waits for the redirect, checks it, exchanges the code, checks the ID token (which must be the saved account's) and
    /// keeps the session. Throws what went wrong in words.
    @MainActor
    static func run(reusing saved: ChatGPTSavedAccount? = nil, account: ChatGPTAccount = .shared, transport: ChatGPTTransport? = nil,
                    defaults: UserDefaults = .standard) async throws -> ChatGPTSession {
        let transport = transport ?? ChatGPTHTTP.liveTransport()
        let hostID = ChatGPTHost.hostID(defaults: defaults)
        let savedClient = saved?.clientID
        let isRegistration = saved == nil

        let waiter = ChatGPTCallbackWaiter()
        let server = ChatGPTLoopbackServer { callback in waiter.finish(.success(callback)) }
        let port: UInt16
        do {
            port = try await server.start(preferred: ChatGPTAuth.preferredPort)
        } catch {
            throw ChatGPTSignInError.listener
        }
        defer { server.stop() }

        let redirect = "http://127.0.0.1:\(port)" + ChatGPTAuth.callbackPath
        let verifier = ChatGPTPKCE.randomString()
        let state = ChatGPTPKCE.randomString(byteCount: 16)
        let nonce = ChatGPTPKCE.randomString(byteCount: 16)
        guard let url = ChatGPTAuthorizeURL.make(clientID: savedClient ?? ChatGPTAuth.registrationClientID, isRegistration: isRegistration,
                                                 agentName: ConstantsHomeView.applicationName, hostID: hostID, redirectURI: redirect,
                                                 state: state, nonce: nonce, codeChallenge: ChatGPTPKCE.challenge(for: verifier)) else {
            throw ChatGPTSignInError.cannotOpenBrowser
        }

        let sheet = ChatGPTSafariSheet(waiter: waiter)
        guard sheet.present(url) else { throw ChatGPTSignInError.cannotOpenBrowser }
        let timeout = Task {
            do {
                try await Task.sleep(nanoseconds: UInt64(ChatGPTAuth.signInTimeout * 1_000_000_000))
            } catch {
                return
            }
            waiter.finish(.failure(ChatGPTSignInError.timedOut))
        }
        defer { timeout.cancel() }

        let callback: ChatGPTCallback
        do {
            callback = try await waiter.wait()
        } catch {
            await sheet.dismiss()
            throw error
        }
        await sheet.dismiss()

        if let error = callback.error {
            if error == "access_denied" { throw ChatGPTSignInError.denied }
            // A client that OpenAI no longer knows is forgotten: the next try registers again.
            if let client = savedClient { ChatGPTHost.forget(clientID: client, defaults: defaults) }
            throw ChatGPTSignInError.exchangeFailed(error)
        }
        guard callback.state == state else { throw ChatGPTSignInError.mismatch }
        guard let code = callback.code, !code.isEmpty else { throw ChatGPTSignInError.missingCode }
        let clientID: String
        if let client = savedClient {
            if let issued = callback.clientID, issued != client { throw ChatGPTSignInError.mismatch }
            clientID = client
        } else {
            guard let issued = callback.clientID, !issued.isEmpty else { throw ChatGPTSignInError.registrationMissing }
            clientID = issued
        }

        let exchange = ChatGPTHTTP.form(url: ChatGPTAuth.tokenURL, fields: [
            ("grant_type", "authorization_code"),
            ("client_id", clientID),
            ("code", code),
            ("code_verifier", verifier),
            ("redirect_uri", redirect),
            ("resource", ChatGPTAuth.resource)
        ])
        let result: (Data, Int)
        do {
            result = try await transport(exchange)
        } catch {
            throw ChatGPTSignInError.network(error.localizedDescription)
        }
        guard result.1 == 200, let tokens = ChatGPTTokenParser.parse(result.0), let refresh = tokens.refreshToken, !refresh.isEmpty,
              let idToken = tokens.idToken else {
            let failure = ChatGPTTokenParser.oauthError(result.0)?.code
            if let client = savedClient, failure == "invalid_client" || failure == "unauthorized_client" {
                ChatGPTHost.forget(clientID: client, defaults: defaults)
            }
            throw ChatGPTSignInError.exchangeFailed(failure)
        }
        let scopes = tokens.scopes.isEmpty ? (callback.scope ?? "").split(separator: " ").map(String.init) : tokens.scopes
        guard scopes.contains(ChatGPTAuth.directScope) else { throw ChatGPTSignInError.planUsageOff }

        guard let jwt = ChatGPTJWT.parse(idToken) else { throw ChatGPTSignInError.identity }
        let identity: ChatGPTIdentity
        switch ChatGPTIDToken.validate(jwt, clientID: clientID, nonce: nonce, now: Date()) {
        case .failure: throw ChatGPTSignInError.identity
        case let .success(value): identity = value
        }
        var jwks: ChatGPTJWKS?
        if let keys = try? await transport(URLRequest(url: URL(string: ChatGPTAuth.jwksURL)!)), keys.1 == 200 { jwks = ChatGPTJWKS.parse(keys.0) }
        if ChatGPTJWKS.check(jwt, with: jwks) == .invalid { throw ChatGPTSignInError.identity }

        // A returning account is confirmed by its verified identity before anything is replaced; tokens of another account are given back.
        guard ChatGPTAccountRegistry.identityMatches(saved, subject: identity.subject) else {
            _ = try? await transport(ChatGPTHTTP.form(url: ChatGPTAuth.revocationURL, fields: [
                ("token", refresh), ("token_type_hint", "refresh_token"), ("client_id", clientID)
            ]))
            throw ChatGPTSignInError.otherAccount
        }

        let now = Date()
        let session = ChatGPTSession(clientID: clientID, hostID: hostID, subject: identity.subject, email: identity.email,
                                     accessToken: tokens.accessToken, refreshToken: refresh, idToken: idToken,
                                     expiresAt: now.addingTimeInterval(tokens.expiresIn), scopes: scopes, savedAt: now)
        guard await account.save(session) else { throw ChatGPTSignInError.saveFailed }
        ChatGPTHost.remember(ChatGPTSavedAccount(subject: identity.subject, email: identity.email, clientID: clientID), defaults: defaults)
        return session
    }
}

// MARK: - The card on the settings screen

/// What replaces the API key rows when the service is ChatGPT: why a subscription is needed, the sign-in button, and for a
/// signed-in person the account, the plan note, a link to the usage page and sign-out. One list row, so that the card stays whole.
struct FoodPhotoChatGPTCard: View {
    @Binding var signedIn: Bool
    @State private var email: String?
    /// The account that signed in last, offered after a sign-out.
    @State private var savedAccount: ChatGPTSavedAccount? = ChatGPTHost.lastAccount()
    @State private var working = false
    @State private var problem: String?
    @State private var notice: String?
    @State private var showsWelcome = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(ExperimentalTexts.text("foodPhoto.chatGPT.heading", "Use your ChatGPT plan")).font(.headline)
            Text(ExperimentalTexts.text("foodPhoto.chatGPT.requires", "Sign in with ChatGPT to use your plan instead of an API key. This needs a ChatGPT Plus or Pro subscription: a free account does not work. The usage limit of your plan applies."))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if signedIn {
                signedInContent
            } else {
                signedOutContent
            }
            if let notice = notice { FoodPhotoCallout(text: notice, tone: .warning) }
            if let problem = problem { FoodPhotoCallout(text: problem, tone: .error) }
        }
        .foodPhotoInnerRow()
        .task { email = await ChatGPTAccount.shared.session()?.email }
        .alert(ExperimentalTexts.text("foodPhoto.chatGPT.welcome.title", "You're using your ChatGPT plan"), isPresented: $showsWelcome) {
            Button(ExperimentalTexts.text("foodPhoto.chatGPT.welcome.ok", "Got it"), role: .cancel) {}
        } message: {
            Text(ExperimentalTexts.text("foodPhoto.chatGPT.welcome.message", "Eligible usage in this app uses your ChatGPT plan. Manage usage in your ChatGPT settings."))
        }
    }

    /// One button for a first sign-in. Once an account has signed in here, "Sign in as" reuses the client OpenAI issued for it and
    /// the second button registers a new client, which another ChatGPT account needs.
    @ViewBuilder
    private var signedOutContent: some View {
        if working {
            Button {} label: {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(ExperimentalTexts.text("foodPhoto.chatGPT.signingIn", "Waiting for ChatGPT…"))
                }
            }
            .buttonStyle(FoodPhotoButtonStyle(kind: .primary))
            .disabled(true)
        } else if let saved = savedAccount {
            Button {
                signIn(reusing: saved)
            } label: {
                Text(String(format: ExperimentalTexts.text("foodPhoto.chatGPT.signInAs", "Sign in as %@"),
                            saved.email ?? ExperimentalTexts.text("foodPhoto.chatGPT.signedIn", "Signed in")))
            }
            .buttonStyle(FoodPhotoButtonStyle(kind: .primary))
            Button {
                signIn(reusing: nil)
            } label: {
                Text(ExperimentalTexts.text("foodPhoto.chatGPT.differentAccount", "Use a different ChatGPT account"))
            }
            .buttonStyle(FoodPhotoButtonStyle(kind: .secondary))
        } else {
            Button {
                signIn(reusing: nil)
            } label: {
                Text(ExperimentalTexts.text("foodPhoto.chatGPT.signIn", "Continue with ChatGPT"))
            }
            .buttonStyle(FoodPhotoButtonStyle(kind: .primary))
        }
    }

    @ViewBuilder
    private var signedInContent: some View {
        HStack {
            Text(ExperimentalTexts.text("foodPhoto.chatGPT.account", "ChatGPT account"))
            Spacer()
            Text(email ?? ExperimentalTexts.text("foodPhoto.chatGPT.signedIn", "Signed in")).foregroundStyle(.secondary)
        }
        HStack {
            Text(ExperimentalTexts.text("foodPhoto.chatGPT.using", "Using ChatGPT plan"))
            Spacer()
            if let url = URL(string: ChatGPTAuth.usageSettingsURL) {
                Link(ExperimentalTexts.text("foodPhoto.chatGPT.manage", "Manage usage"), destination: url)
            }
        }
        Button(ExperimentalTexts.text("foodPhoto.chatGPT.signOut", "Sign out"), role: .destructive) {
            signOut()
        }
        .buttonStyle(FoodPhotoButtonStyle(kind: .destructive))
        .disabled(working)
    }

    private func signIn(reusing saved: ChatGPTSavedAccount?) {
        working = true
        problem = nil
        notice = nil
        Task { @MainActor in
            defer { savedAccount = ChatGPTHost.lastAccount() }
            do {
                let session = try await ChatGPTSignIn.run(reusing: saved)
                email = session.email
                signedIn = true
                let defaults = UserDefaults.standard
                if !defaults.bool(forKey: ChatGPTHost.welcomeKey) {
                    defaults.set(true, forKey: ChatGPTHost.welcomeKey)
                    showsWelcome = true
                }
            } catch let error as ChatGPTSignInError where error == .cancelled {
                // The person closed the sheet: nothing to report.
            } catch {
                problem = error.localizedDescription
            }
            working = false
        }
    }

    private func signOut() {
        working = true
        Task { @MainActor in
            let confirmed = await ChatGPTAccount.shared.signOut()
            signedIn = false
            email = nil
            savedAccount = ChatGPTHost.lastAccount()
            if !confirmed {
                notice = ExperimentalTexts.text("foodPhoto.chatGPT.signOutUnconfirmed", "You are signed out in this app, but ChatGPT did not confirm it. To be sure, disconnect the app in ChatGPT's settings.")
            }
            working = false
        }
    }
}
