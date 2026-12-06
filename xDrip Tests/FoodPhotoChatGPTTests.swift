//
//  FoodPhotoChatGPTTests.swift
//  xdripTests
//
//  Sign in with ChatGPT for the food photo (`FoodPhotoChatGPT.swift`). The expected values come from
//  `tools/food_photo_chatgpt_reference.py`: the PKCE challenge is the published vector of RFC 7636 appendix B, the
//  authorize addresses are built there with urllib's percent-encoding, and the RS256 token, the modulus of its key and the
//  DER of the public key were made there with a throw-away 2048-bit RSA key (`cryptography`; PKCS#1 v1.5 signatures are
//  deterministic). Nothing here talks to OpenAI: the network is a stub, and the loopback listener is reached on 127.0.0.1.
//

import Network
import XCTest
@testable import xdrip

final class FoodPhotoChatGPTTests: XCTestCase {
    // MARK: Vectors from the Python reference

    private let rfcVerifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    private let rfcChallenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
    private let hostID = "urn:uuid:7c1f2b0e-3a4d-4c55-9a60-1d2e3f4a5b6c"
    private let modulus = "xcDuuFWaZBZ_Bol8PKNptSjeBUN74neASsx74iwY0BwdkN7PX99BHLnBOZb0oKVA3aN6nMa5q7azylzFiAHesLmD6A5KyjLTjNs7zXMugXoQ6EFcKOfh2lE9-2IT6d3IxlxNkIAKVoPgydZe45k28Y-sNIIMby5G_PVXv_wte-sfvwFeOoOr18MJFHnFvsG50HA6_nsd_6nlfZ2errS0m1kldoDCNWL1akytDQ1PY0UXj-AIrIsUa5YNmYglDv1KpYPgU1hd87NN2Y8ZQc6RnhbvdPsqjUceUglycI1v0h12-Y0TQv1l01RThmlrs_xkbD2nYsnqcWlrbL73k8nrkw"
    private let derBase64 = "MIIBCgKCAQEAxcDuuFWaZBZ/Bol8PKNptSjeBUN74neASsx74iwY0BwdkN7PX99BHLnBOZb0oKVA3aN6nMa5q7azylzFiAHesLmD6A5KyjLTjNs7zXMugXoQ6EFcKOfh2lE9+2IT6d3IxlxNkIAKVoPgydZe45k28Y+sNIIMby5G/PVXv/wte+sfvwFeOoOr18MJFHnFvsG50HA6/nsd/6nlfZ2errS0m1kldoDCNWL1akytDQ1PY0UXj+AIrIsUa5YNmYglDv1KpYPgU1hd87NN2Y8ZQc6RnhbvdPsqjUceUglycI1v0h12+Y0TQv1l01RThmlrs/xkbD2nYsnqcWlrbL73k8nrkwIDAQAB"
    private let token = "eyJhbGciOiJSUzI1NiIsImtpZCI6InRlc3Qta2V5LTEiLCJ0eXAiOiJKV1QifQ.eyJpc3MiOiJodHRwczovL2F1dGgub3BlbmFpLmNvbSIsImF1ZCI6WyJjbGllbnQtYWJjIl0sInN1YiI6InVzZXItMTIzIiwiZW1haWwiOiJwZXJzb25AZXhhbXBsZS5jb20iLCJub25jZSI6Im5vbmNlLTQ1NiIsImlhdCI6MTcwMDAwMDAwMCwiZXhwIjo0MTAyNDQ0ODAwfQ.tvxyzTWKAo-DbnW83Prq_cZXgRa7R-GTXqabIv3FvfgdUWyw2ksCJLTRm_4UNbmOEJ5jzs99NP0kdWFekTgeBUTcUcGiEFewG9ILZ2U640RKiVFdaa-ywnaSOHiTUGG6f8W_KVgyXvRXAKFOJrsHEvukiyk2qcF0m-auHHVsJhxJy_6ohe6urtEPKvS2_rSKyVEBaJ_B8Hd6siiuZV9COl_8eag08y10zEN1xTx2lW2j3-X1kcR85A2A50YhlPGqxutq8HJfhyyU1ei8RgvM1LdV15BWdDwBN6R1z1ZooX2n3S8Dh2yLNgU-e_4-CtQFW4zbPHkGH_T1qaePsuHbYA"

    private let scopeText = "openid%20profile%20email%20offline_access%20resource.invoke%20chatgpt.tokens.use.direct"

    // MARK: PKCE and the authorize address

    func testThePkceChallengeIsTheRfcVector() {
        XCTAssertEqual(ChatGPTPKCE.challenge(for: rfcVerifier), rfcChallenge)
    }

    func testRandomStringsAreBase64UrlAndDiffer() {
        let first = ChatGPTPKCE.randomString()
        let second = ChatGPTPKCE.randomString()
        XCTAssertEqual(first.count, 43)
        XCTAssertNotEqual(first, second)
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        XCTAssertNil(first.rangeOfCharacter(from: allowed.inverted))
    }

    func testTheAuthorizeAddressOfAFirstSignIn() throws {
        let url = try XCTUnwrap(ChatGPTAuthorizeURL.make(clientID: "dynamic_agent_client", isRegistration: true, agentName: "xDrip4iOS", hostID: hostID,
                                                         redirectURI: "http://127.0.0.1:1455/auth/callback", state: "state-123", nonce: "nonce-456",
                                                         codeChallenge: rfcChallenge))
        let expected = "https://auth.openai.com/api/accounts/authorize?response_type=code&client_id=dynamic_agent_client"
            + "&redirect_uri=http%3A%2F%2F127.0.0.1%3A1455%2Fauth%2Fcallback&scope=\(scopeText)&resource=https%3A%2F%2Fapi.openai.com%2Fv1"
            + "&state=state-123&nonce=nonce-456&code_challenge=\(rfcChallenge)&code_challenge_method=S256"
            + "&ext_agent_host_id=urn%3Auuid%3A7c1f2b0e-3a4d-4c55-9a60-1d2e3f4a5b6c&agent_name_hint=xDrip4iOS"
        XCTAssertEqual(url.absoluteString, expected)
    }

    func testTheAuthorizeAddressOfALaterSignInHasNoNameHint() throws {
        let url = try XCTUnwrap(ChatGPTAuthorizeURL.make(clientID: "client-abc", isRegistration: false, agentName: "xDrip4iOS", hostID: hostID,
                                                         redirectURI: "http://127.0.0.1:54321/auth/callback", state: "state-123", nonce: "nonce-456",
                                                         codeChallenge: rfcChallenge))
        let expected = "https://auth.openai.com/api/accounts/authorize?response_type=code&client_id=client-abc"
            + "&redirect_uri=http%3A%2F%2F127.0.0.1%3A54321%2Fauth%2Fcallback&scope=\(scopeText)&resource=https%3A%2F%2Fapi.openai.com%2Fv1"
            + "&state=state-123&nonce=nonce-456&code_challenge=\(rfcChallenge)&code_challenge_method=S256"
            + "&ext_agent_host_id=urn%3Auuid%3A7c1f2b0e-3a4d-4c55-9a60-1d2e3f4a5b6c"
        XCTAssertEqual(url.absoluteString, expected)
    }

    // MARK: What the browser sends to the loopback address

    func testTheCallbackIsRead() {
        let text = "GET /auth/callback?code=abc%2F123&state=s-1&scope=openid+chatgpt.tokens.use.direct&client_id=client-abc HTTP/1.1\r\nHost: 127.0.0.1:1455\r\n\r\n"
        XCTAssertEqual(ChatGPTLoopbackRequest.parse(text),
                       .callback(ChatGPTCallback(code: "abc/123", state: "s-1", scope: "openid chatgpt.tokens.use.direct", clientID: "client-abc", error: nil, errorDescription: nil)))
    }

    func testADeniedCallbackCarriesTheError() {
        let text = "GET /auth/callback?error=access_denied&error_description=User%20said%20no&state=s-1 HTTP/1.1\r\n\r\n"
        XCTAssertEqual(ChatGPTLoopbackRequest.parse(text),
                       .callback(ChatGPTCallback(code: nil, state: "s-1", scope: nil, clientID: nil, error: "access_denied", errorDescription: "User said no")))
    }

    func testOtherRequestsAreNotTheCallback() {
        XCTAssertEqual(ChatGPTLoopbackRequest.parse("GET /favicon.ico HTTP/1.1\r\n\r\n"), .other)
        XCTAssertEqual(ChatGPTLoopbackRequest.parse("GET /callback?code=x HTTP/1.1\r\n\r\n"), .other)
        XCTAssertEqual(ChatGPTLoopbackRequest.parse("POST /auth/callback?code=x HTTP/1.1\r\n\r\n"), .other)
        // The first line has not arrived completely.
        XCTAssertNil(ChatGPTLoopbackRequest.parse("GET /auth/callback?code=x"))
    }

    // MARK: Tokens

    func testATokenResponseIsRead() throws {
        let data = Data(#"{"access_token":"a1","refresh_token":"r1","id_token":"i1","token_type":"Bearer","expires_in":3600,"scope":"openid chatgpt.tokens.use.direct"}"#.utf8)
        let tokens = try XCTUnwrap(ChatGPTTokenParser.parse(data))
        XCTAssertEqual(tokens, ChatGPTTokenSet(accessToken: "a1", refreshToken: "r1", idToken: "i1", expiresIn: 3600, scopes: ["openid", "chatgpt.tokens.use.direct"]))
        XCTAssertNil(ChatGPTTokenParser.parse(Data(#"{"refresh_token":"r1"}"#.utf8)))
        XCTAssertNil(ChatGPTTokenParser.parse(Data("not json".utf8)))
        let bare = try XCTUnwrap(ChatGPTTokenParser.parse(Data(#"{"access_token":"a2"}"#.utf8)))
        XCTAssertEqual(bare.expiresIn, 3600)
        XCTAssertNil(bare.refreshToken)
        XCTAssertEqual(bare.scopes, [])
    }

    func testOAuthErrorsAreRead() {
        XCTAssertEqual(ChatGPTTokenParser.oauthError(Data(#"{"error":"invalid_grant","error_description":"expired"}"#.utf8))?.code, "invalid_grant")
        XCTAssertEqual(ChatGPTTokenParser.oauthError(Data(#"{"error":"invalid_grant","error_description":"expired"}"#.utf8))?.description, "expired")
        XCTAssertEqual(ChatGPTTokenParser.oauthError(Data(#"{"error":{"code":"refresh_token_reused","message":"used"}}"#.utf8))?.code, "refresh_token_reused")
        XCTAssertNil(ChatGPTTokenParser.oauthError(Data(#"{"ok":true}"#.utf8)))
    }

    func testOnlyAUnusableRefreshTokenEndsTheSignIn() {
        for code in ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused"] {
            XCTAssertTrue(ChatGPTRefreshPolicy.isTerminal(status: 400, code: code), code)
            XCTAssertTrue(ChatGPTRefreshPolicy.isTerminal(status: 401, code: code), code)
            XCTAssertFalse(ChatGPTRefreshPolicy.isTerminal(status: 503, code: code), code)
        }
        XCTAssertFalse(ChatGPTRefreshPolicy.isTerminal(status: 400, code: "invalid_client"))
        XCTAssertFalse(ChatGPTRefreshPolicy.isTerminal(status: 400, code: nil))
        XCTAssertFalse(ChatGPTRefreshPolicy.isTerminal(status: 0, code: "invalid_grant"))
    }

    func testASessionRoundTripsAndKnowsWhenToRefresh() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let session = makeSession(expiresIn: 3600, now: now)
        let text = try XCTUnwrap(session.encoded())
        XCTAssertEqual(ChatGPTSession.decode(text), session)
        XCTAssertNil(ChatGPTSession.decode("not json"))
        XCTAssertTrue(session.hasPlanPermission)
        var without = session
        without.scopes = ["openid"]
        XCTAssertFalse(without.hasPlanPermission)
        XCTAssertFalse(session.needsRefresh(now: now))
        XCTAssertFalse(session.needsRefresh(now: now.addingTimeInterval(3600 - 121)))
        XCTAssertTrue(session.needsRefresh(now: now.addingTimeInterval(3600 - 120)))
        XCTAssertTrue(session.needsRefresh(now: now.addingTimeInterval(4000)))
    }

    func testTheHostIsKeptAndTheAccountsAreRemembered() {
        let suite = "FoodPhotoChatGPTTests.host"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let first = ChatGPTHost.hostID(defaults: defaults)
        XCTAssertTrue(first.hasPrefix("urn:uuid:"))
        XCTAssertNotNil(UUID(uuidString: String(first.dropFirst("urn:uuid:".count))))
        XCTAssertEqual(ChatGPTHost.hostID(defaults: defaults), first)
        XCTAssertEqual(ChatGPTHost.accounts(defaults: defaults), [])
        XCTAssertNil(ChatGPTHost.lastAccount(defaults: defaults))
        let one = ChatGPTSavedAccount(subject: "user-1", email: "one@example.com", clientID: "client-1")
        let two = ChatGPTSavedAccount(subject: "user-2", email: nil, clientID: "client-2")
        ChatGPTHost.remember(one, defaults: defaults)
        ChatGPTHost.remember(two, defaults: defaults)
        XCTAssertEqual(ChatGPTHost.accounts(defaults: defaults), [two, one])
        XCTAssertEqual(ChatGPTHost.lastAccount(defaults: defaults), two)
        // The account that signs in again moves to the front.
        ChatGPTHost.remember(one, defaults: defaults)
        XCTAssertEqual(ChatGPTHost.lastAccount(defaults: defaults), one)
        ChatGPTHost.forget(clientID: "client-1", defaults: defaults)
        XCTAssertEqual(ChatGPTHost.accounts(defaults: defaults), [two])
        ChatGPTHost.forget(clientID: "client-2", defaults: defaults)
        XCTAssertNil(defaults.object(forKey: ChatGPTHost.accountsKey))
        // Something unreadable is no account.
        defaults.set(Data("nonsense".utf8), forKey: ChatGPTHost.accountsKey)
        XCTAssertEqual(ChatGPTHost.accounts(defaults: defaults), [])
        defaults.removePersistentDomain(forName: suite)
    }

    /// OpenAI binds an issued client to one account and workspace: a client is kept per verified identity, and only that identity
    /// may sign in with it.
    func testTheRegistryKeepsOneClientPerAccountNewestFirst() {
        let one = ChatGPTSavedAccount(subject: "user-1", email: "one@example.com", clientID: "client-1")
        let two = ChatGPTSavedAccount(subject: "user-2", email: nil, clientID: "client-2")
        var list = ChatGPTAccountRegistry.upserting(one, into: [])
        XCTAssertEqual(list, [one])
        list = ChatGPTAccountRegistry.upserting(two, into: list)
        XCTAssertEqual(list, [two, one])
        // The same person registering again (a new client) replaces the older entry.
        let oneAgain = ChatGPTSavedAccount(subject: "user-1", email: "new@example.com", clientID: "client-1b")
        list = ChatGPTAccountRegistry.upserting(oneAgain, into: list)
        XCTAssertEqual(list, [oneAgain, two])
        XCTAssertEqual(ChatGPTAccountRegistry.removing(clientID: "client-2", from: list), [oneAgain])
        XCTAssertEqual(ChatGPTAccountRegistry.removing(clientID: "unknown", from: list), list)
        let many = (0 ..< 7).map { ChatGPTSavedAccount(subject: "user-\($0)", email: nil, clientID: "client-\($0)") }
        let limited = many.reduce([ChatGPTSavedAccount]()) { ChatGPTAccountRegistry.upserting($1, into: $0, limit: 3) }
        XCTAssertEqual(limited.map(\.subject), ["user-6", "user-5", "user-4"])

        XCTAssertTrue(ChatGPTAccountRegistry.identityMatches(nil, subject: "anyone"))
        XCTAssertTrue(ChatGPTAccountRegistry.identityMatches(one, subject: "user-1"))
        XCTAssertFalse(ChatGPTAccountRegistry.identityMatches(one, subject: "user-2"))
    }

    // MARK: The ID token

    func testTheIdTokenIsValidatedAndItsSignatureChecked() throws {
        let jwt = try XCTUnwrap(ChatGPTJWT.parse(token))
        XCTAssertEqual(jwt.header["kid"] as? String, "test-key-1")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(try ChatGPTIDToken.validate(jwt, clientID: "client-abc", nonce: "nonce-456", now: now).get(),
                       ChatGPTIdentity(subject: "user-123", email: "person@example.com"))
        XCTAssertEqual(ChatGPTIDToken.validate(jwt, clientID: "client-other", nonce: "nonce-456", now: now), .failure(.audience))
        XCTAssertEqual(ChatGPTIDToken.validate(jwt, clientID: "client-abc", nonce: "nonce-other", now: now), .failure(.nonce))
        XCTAssertEqual(ChatGPTIDToken.validate(jwt, clientID: "client-abc", nonce: "nonce-456", now: Date(timeIntervalSince1970: 4_200_000_000)), .failure(.expired))
        // A refresh brings no nonce to compare.
        XCTAssertNoThrow(try ChatGPTIDToken.validate(jwt, clientID: "client-abc", nonce: nil, now: now).get())

        let jwks = try XCTUnwrap(ChatGPTJWKS.parse(Data(jwksText(kid: "test-key-1").utf8)))
        XCTAssertEqual(ChatGPTJWKS.check(jwt, with: jwks), .verified)
        XCTAssertEqual(ChatGPTJWKS.check(jwt, with: nil), .unverifiable)
        let otherKey = try XCTUnwrap(ChatGPTJWKS.parse(Data(jwksText(kid: "another-key").utf8)))
        XCTAssertEqual(ChatGPTJWKS.check(jwt, with: otherKey), .unverifiable)
    }

    func testATamperedIdTokenFailsItsSignature() throws {
        // The payload is changed (the subject becomes "user-124") and the signature is kept.
        var parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let payload = try XCTUnwrap(ChatGPTBase64URL.decode(parts[1]))
        let changed = String(decoding: payload, as: UTF8.self).replacingOccurrences(of: "user-123", with: "user-124")
        parts[1] = ChatGPTBase64URL.encode(Data(changed.utf8))
        let jwt = try XCTUnwrap(ChatGPTJWT.parse(parts.joined(separator: ".")))
        let jwks = try XCTUnwrap(ChatGPTJWKS.parse(Data(jwksText(kid: "test-key-1").utf8)))
        XCTAssertEqual(ChatGPTJWKS.check(jwt, with: jwks), .invalid)
    }

    func testTheClaimsAreChecked() {
        func jwt(_ claims: [String: Any], alg: String = "RS256") -> ChatGPTJWT {
            ChatGPTJWT(header: ["alg": alg], claims: claims, signingInput: Data(), signature: Data())
        }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let good: [String: Any] = ["iss": "https://auth.openai.com", "aud": "client-abc", "sub": "user-1", "exp": 1_900_000_000, "nonce": "n"]
        XCTAssertEqual(ChatGPTIDToken.validate(jwt(good), clientID: "client-abc", nonce: "n", now: now), .success(ChatGPTIdentity(subject: "user-1", email: nil)))
        XCTAssertEqual(ChatGPTIDToken.validate(jwt(good, alg: "none"), clientID: "client-abc", nonce: "n", now: now), .failure(.algorithm))
        XCTAssertEqual(ChatGPTIDToken.validate(jwt(good.merging(["iss": "https://evil.example"]) { $1 }), clientID: "client-abc", nonce: "n", now: now), .failure(.issuer))
        XCTAssertEqual(ChatGPTIDToken.validate(jwt(good.merging(["aud": 5]) { $1 }), clientID: "client-abc", nonce: "n", now: now), .failure(.audience))
        XCTAssertEqual(ChatGPTIDToken.validate(jwt(good.merging(["exp": 1_700_000_000]) { $1 }), clientID: "client-abc", nonce: "n", now: now), .failure(.expired))
        XCTAssertEqual(ChatGPTIDToken.validate(jwt(good.merging(["sub": ""]) { $1 }), clientID: "client-abc", nonce: "n", now: now), .failure(.subject))
        var withoutExpiry = good
        withoutExpiry["exp"] = nil
        XCTAssertEqual(ChatGPTIDToken.validate(jwt(withoutExpiry), clientID: "client-abc", nonce: "n", now: now), .failure(.expired))
    }

    func testThePublicKeyIsBuiltAsPkcs1Der() throws {
        let der = ChatGPTRSA.publicKeyDER(modulus: try XCTUnwrap(ChatGPTBase64URL.decode(modulus)), exponent: Data([1, 0, 1]))
        XCTAssertEqual(der.base64EncodedString(), derBase64)
        // Leading zeros are dropped and one is added when the top bit is set.
        XCTAssertEqual(ChatGPTRSA.derInteger(Data([0, 0, 0x7f])), [0x02, 0x01, 0x7f])
        XCTAssertEqual(ChatGPTRSA.derInteger(Data([0x80])), [0x02, 0x02, 0x00, 0x80])
        XCTAssertEqual(ChatGPTRSA.derLength(127), [127])
        XCTAssertEqual(ChatGPTRSA.derLength(128), [0x81, 0x80])
        XCTAssertEqual(ChatGPTRSA.derLength(266), [0x82, 0x01, 0x0a])
    }

    // MARK: Problems and errors

    func testTheErrorCodesAreMapped() {
        func map(_ status: Int, _ code: String?, param: String? = nil, message: String? = nil) -> ChatGPTProblem {
            ChatGPTProblem.map(status: status, code: code, param: param, message: message)
        }
        XCTAssertEqual(map(403, "subscription_sharing_user_not_eligible"), .notEligible)
        XCTAssertEqual(map(429, "subscription_sharing_usage_limit_exceeded"), .usageLimit)
        XCTAssertEqual(map(503, "subscription_sharing_usage_unavailable"), .temporarilyUnavailable)
        XCTAssertEqual(map(503, "subscription_sharing_user_unavailable"), .temporarilyUnavailable)
        XCTAssertEqual(map(400, "subscription_sharing_unsupported_capability", param: "model"), .unsupported("model"))
        XCTAssertEqual(map(401, "subscription_sharing_invalid_user"), .signInAgain)
        XCTAssertEqual(map(403, "subscription_sharing_route_not_supported", message: "route"), .restricted("route"))
        XCTAssertEqual(map(403, "chatpass_v2_scope_not_authorized"), .restricted(nil))
        XCTAssertEqual(map(401, nil), .signInAgain)
        XCTAssertEqual(map(403, nil, message: "region"), .restricted("region"))
        XCTAssertEqual(map(429, nil), .usageLimit)
        XCTAssertEqual(map(503, nil), .temporarilyUnavailable)
        XCTAssertEqual(map(500, "server_error"), .other(status: 500, code: "server_error"))
        // Inside a stream there is no HTTP status.
        XCTAssertEqual(map(0, nil, message: "overloaded"), .streamFailed("overloaded"))
        XCTAssertEqual(map(0, "subscription_sharing_usage_limit_exceeded"), .usageLimit)
    }

    func testEveryProblemHasAText() {
        let problems: [ChatGPTProblem] = [.signedOut, .signInAgain, .notEligible, .planUsageOff, .usageLimit, .temporarilyUnavailable,
                                          .restricted(nil), .restricted("region"), .unsupported("model"), .streamFailed("x"), .other(status: 500, code: nil)]
        for problem in problems { XCTAssertFalse(problem.text.isEmpty) }
        XCTAssertTrue(ChatGPTProblem.usageLimit.text.contains("chatgpt.com/settings/usage"))
        XCTAssertTrue(ChatGPTProblem.notEligible.text.contains("Plus or Pro"))
        XCTAssertEqual(FoodPhotoEngineError.chatGPT(.usageLimit).errorDescription, ChatGPTProblem.usageLimit.text)
    }

    func testAnErrorBodyIsRead() {
        let body = ChatGPTErrorBody.parse(Data(#"{"error":{"code":"subscription_sharing_unsupported_capability","message":"no","param":"tools"}}"#.utf8))
        XCTAssertEqual(body.code, "subscription_sharing_unsupported_capability")
        XCTAssertEqual(body.message, "no")
        XCTAssertEqual(body.param, "tools")
        XCTAssertEqual(ChatGPTErrorBody.problem(status: 400, data: Data(#"{"error":{"code":"subscription_sharing_unsupported_capability","param":"tools"}}"#.utf8)), .unsupported("tools"))
        XCTAssertEqual(ChatGPTErrorBody.problem(status: 503, data: Data("<html>".utf8)), .temporarilyUnavailable)
    }

    // MARK: The request and the stream

    func testTheRequestUsesThePlanRoute() throws {
        let input = FoodPhotoEngineInput(jpeg: Data([1, 2, 3]), labels: [], volumeMl: 400, hint: "pasta", languageCode: "en")
        let body = try XCTUnwrap(ChatGPTRequest.body(model: "gpt-test", jpeg: Data([1, 2, 3]), input: input))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(object["model"] as? String, "gpt-test")
        XCTAssertEqual(object["store"] as? Bool, false)
        XCTAssertEqual(object["stream"] as? Bool, true)
        XCTAssertEqual(object["instructions"] as? String, FoodPhotoPrompt.cloudSystem)
        for forbidden in ["temperature", "top_p", "max_output_tokens", "previous_response_id", "truncation", "user", "text", "tools"] {
            XCTAssertNil(object[forbidden], forbidden)
        }
        let message = try XCTUnwrap((object["input"] as? [[String: Any]])?.first)
        XCTAssertEqual(message["role"] as? String, "user")
        let parts = try XCTUnwrap(message["content"] as? [[String: Any]])
        XCTAssertEqual(parts.map { $0["type"] as? String }, ["input_text", "input_image"])
        XCTAssertEqual(parts[1]["image_url"] as? String, "data:image/jpeg;base64,AQID")

        let request = ChatGPTRequest.request(accessToken: "tok", body: body)
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "authorization"), "Bearer tok")
        XCTAssertEqual(request.value(forHTTPHeaderField: "accept"), "text/event-stream")
        let models = ChatGPTRequest.modelsRequest(accessToken: "tok")
        XCTAssertEqual(models.url?.absoluteString, "https://api.openai.com/v1/models")
        XCTAssertEqual(models.value(forHTTPHeaderField: "authorization"), "Bearer tok")
    }

    func testAFormIsEncoded() throws {
        let request = ChatGPTHTTP.form(url: ChatGPTAuth.tokenURL, fields: [("grant_type", "refresh_token"), ("refresh_token", "a b/c"), ("resource", ChatGPTAuth.resource)])
        XCTAssertEqual(request.url?.absoluteString, "https://auth.openai.com/api/accounts/oauth/token")
        XCTAssertEqual(request.value(forHTTPHeaderField: "content-type"), "application/x-www-form-urlencoded")
        XCTAssertEqual(String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self),
                       "grant_type=refresh_token&refresh_token=a%20b%2Fc&resource=https%3A%2F%2Fapi.openai.com%2Fv1")
    }

    private let answerJSON = #"{"items":[{"name":"rice","share":0.7},{"name":"egg","share":0.3}],"note":"Rice and egg."}"#

    private func stream(_ events: [[String: Any]]) throws -> [String] {
        try events.map { event in
            let data = try JSONSerialization.data(withJSONObject: event, options: [.sortedKeys])
            return "data: " + String(decoding: data, as: UTF8.self)
        }
    }

    private func read(_ lines: [String]) -> (reader: ChatGPTStreamReader, ended: Bool) {
        var reader = ChatGPTStreamReader()
        var ended = false
        for line in lines where reader.consume(line: line) {
            ended = true
            break
        }
        return (reader, ended)
    }

    func testAStreamIsReadToItsEnd() throws {
        let half = answerJSON.count / 2
        let lines = try stream([
            ["type": "response.created", "response": ["status": "in_progress"]],
            ["type": "response.output_text.delta", "delta": String(answerJSON.prefix(half))],
            ["type": "response.output_text.delta", "delta": String(answerJSON.dropFirst(half))],
            ["type": "response.completed", "response": ["status": "completed"]],
            ["type": "response.output_text.delta", "delta": "ignored: after the end"]
        ])
        let outcome = read(["event: response.created", ""] + lines)
        XCTAssertTrue(outcome.ended)
        XCTAssertEqual(outcome.reader.ending, .completed)
        let list = try outcome.reader.result()
        XCTAssertEqual(list.items.map(\.name), ["rice", "egg"])
        XCTAssertEqual(list.items.map(\.share), [0.7, 0.3])
        XCTAssertEqual(list.note, "Rice and egg.")
    }

    func testTheAnswerIsTakenFromTheCompletedEventWhenThereWereNoDeltas() throws {
        let lines = try stream([
            ["type": "response.completed", "response": ["output": [["type": "message", "content": [["type": "output_text", "text": answerJSON]]]]]]
        ])
        XCTAssertEqual(try read(lines).reader.result().items.map(\.name), ["rice", "egg"])
        let done = try stream([
            ["type": "response.output_text.done", "text": answerJSON],
            ["type": "response.completed", "response": [:]]
        ])
        XCTAssertEqual(try read(done).reader.result().items.map(\.name), ["rice", "egg"])
    }

    func testAFailedStreamNamesTheProblem() throws {
        let failed = try stream([
            ["type": "response.failed", "response": ["error": ["code": "subscription_sharing_usage_limit_exceeded", "message": "limit"]]]
        ])
        XCTAssertThrowsError(try read(failed).reader.result()) { error in
            XCTAssertEqual(error as? FoodPhotoEngineError, .chatGPT(.usageLimit))
        }
        let errorEvent = try stream([["type": "error", "code": "server_error", "message": "boom"]])
        XCTAssertThrowsError(try read(errorEvent).reader.result()) { error in
            XCTAssertEqual(error as? FoodPhotoEngineError, .chatGPT(.streamFailed("boom")))
        }
    }

    func testAStreamThatStopsEarlyIsACutAnswer() throws {
        let lines = try stream([["type": "response.output_text.delta", "delta": "{\"items\":[{\"name\":\"ri"]])
        let outcome = read(lines)
        XCTAssertFalse(outcome.ended)
        XCTAssertThrowsError(try outcome.reader.result()) { XCTAssertEqual($0 as? FoodPhotoEngineError, .truncated) }
        let incomplete = try stream([["type": "response.incomplete", "response": ["incomplete_details": ["reason": "max_output_tokens"]]]])
        XCTAssertThrowsError(try read(incomplete).reader.result()) { XCTAssertEqual($0 as? FoodPhotoEngineError, .truncated) }
        let filtered = try stream([["type": "response.incomplete", "response": ["incomplete_details": ["reason": "content_filter"]]]])
        XCTAssertThrowsError(try read(filtered).reader.result()) { XCTAssertEqual($0 as? FoodPhotoEngineError, .refused) }
    }

    func testARefusalAndAnUnreadableAnswer() throws {
        let refusal = try stream([
            ["type": "response.refusal.delta", "delta": "I can't help with that."],
            ["type": "response.completed", "response": [:]]
        ])
        XCTAssertThrowsError(try read(refusal).reader.result()) { XCTAssertEqual($0 as? FoodPhotoEngineError, .refused) }
        let prose = try stream([
            ["type": "response.output_text.delta", "delta": "It looks like rice."],
            ["type": "response.completed", "response": [:]]
        ])
        XCTAssertThrowsError(try read(prose).reader.result()) { XCTAssertEqual($0 as? FoodPhotoEngineError, .invalidResponse) }
        // Lines that are not data, and data that is not an object, are skipped.
        var reader = ChatGPTStreamReader()
        for line in ["", ": keep-alive", "event: x", "data: [DONE]", "data: not json", "data: [1]"] { XCTAssertFalse(reader.consume(line: line)) }
        XCTAssertNil(reader.ending)
    }

    func testTheListOfTheAccountsModels() {
        let text = #"{"models":[{"slug":"gpt-a","display_name":"GPT A","visibility":"list"},{"slug":"gpt-hidden","display_name":"H","visibility":"hide"},{"slug":"gpt-b","visibility":"list"},{"slug":"gpt-a","visibility":"list"},{"display_name":"no slug"}]}"#
        let models = ChatGPTModelList.entries(Data(text.utf8))
        XCTAssertEqual(models.map(\.id), ["gpt-a", "gpt-b"])
        XCTAssertEqual(models.map(\.name), ["GPT A", "gpt-b"])
        XCTAssertEqual(models.map(\.isFree), [false, false])
        XCTAssertEqual(ChatGPTModelList.entries(Data("nonsense".utf8)), [])
        XCTAssertEqual(ChatGPTModelList.entries(Data(#"{"data":[{"id":"gpt-c"}]}"#.utf8)).map(\.id), ["gpt-c"])
    }

    // MARK: The account

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeSession(expiresIn: TimeInterval, now: Date) -> ChatGPTSession {
        ChatGPTSession(clientID: "client-abc", hostID: hostID, subject: "user-123", email: "person@example.com", accessToken: "access-1",
                       refreshToken: "refresh-1", idToken: nil, expiresAt: now.addingTimeInterval(expiresIn),
                       scopes: ["openid", ChatGPTAuth.directScope], savedAt: now)
    }

    private final class Recorder {
        private let lock = NSLock()
        private var stored: [URLRequest] = []
        var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return stored }
        func add(_ request: URLRequest) { lock.lock(); stored.append(request); lock.unlock() }
    }

    private func body(_ request: URLRequest) -> String {
        String(decoding: request.httpBody ?? Data(), as: UTF8.self)
    }

    private func makeAccount(store: FoodPhotoMemoryKeyStore, recorder: Recorder, delay: UInt64 = 0, respond: @escaping (URLRequest) -> (Data, Int)) -> ChatGPTAccount {
        let now = self.now
        return ChatGPTAccount(store: { store }, transport: { request in
            recorder.add(request)
            if delay > 0 { try await Task.sleep(nanoseconds: delay) }
            return respond(request)
        }, now: { now })
    }

    private let refreshed = Data(#"{"access_token":"access-2","refresh_token":"refresh-2","expires_in":3600,"scope":"openid chatgpt.tokens.use.direct"}"#.utf8)

    func testAFreshTokenIsUsedAsItIs() async throws {
        let store = FoodPhotoMemoryKeyStore()
        let recorder = Recorder()
        let account = makeAccount(store: store, recorder: recorder) { _ in (self.refreshed, 200) }
        XCTAssertTrue(store.save(apiKey: try XCTUnwrap(makeSession(expiresIn: 3600, now: now).encoded())))
        let token = try await account.accessToken()
        XCTAssertEqual(token, "access-1")
        XCTAssertEqual(recorder.requests.count, 0)
    }

    func testAnExpiringTokenIsRefreshedAndTheRotatedTokenKept() async throws {
        let store = FoodPhotoMemoryKeyStore()
        let recorder = Recorder()
        let account = makeAccount(store: store, recorder: recorder) { _ in (self.refreshed, 200) }
        XCTAssertTrue(store.save(apiKey: try XCTUnwrap(makeSession(expiresIn: 60, now: now).encoded())))
        let token = try await account.accessToken()
        XCTAssertEqual(token, "access-2")
        let request = try XCTUnwrap(recorder.requests.first)
        XCTAssertEqual(request.url?.absoluteString, ChatGPTAuth.tokenURL)
        XCTAssertEqual(body(request), "grant_type=refresh_token&refresh_token=refresh-1&client_id=client-abc&resource=https%3A%2F%2Fapi.openai.com%2Fv1")
        let saved = try XCTUnwrap(ChatGPTSession.decode(try XCTUnwrap(store.apiKey())))
        XCTAssertEqual(saved.accessToken, "access-2")
        XCTAssertEqual(saved.refreshToken, "refresh-2")
        XCTAssertEqual(saved.expiresAt, now.addingTimeInterval(3600))
        XCTAssertEqual(saved.clientID, "client-abc")
        XCTAssertEqual(saved.email, "person@example.com")
        // A token the service refused is refreshed even though it has time left.
        let forced = try await account.accessToken(forceRefresh: true)
        XCTAssertEqual(forced, "access-2")
        XCTAssertEqual(recorder.requests.count, 2)
        XCTAssertEqual(body(recorder.requests[1]), "grant_type=refresh_token&refresh_token=refresh-2&client_id=client-abc&resource=https%3A%2F%2Fapi.openai.com%2Fv1")
    }

    func testTwoRequestsRefreshOnce() async throws {
        let store = FoodPhotoMemoryKeyStore()
        let recorder = Recorder()
        let account = makeAccount(store: store, recorder: recorder, delay: 100_000_000) { _ in (self.refreshed, 200) }
        XCTAssertTrue(store.save(apiKey: try XCTUnwrap(makeSession(expiresIn: 10, now: now).encoded())))
        async let first = account.accessToken()
        async let second = account.accessToken()
        let tokens = try await [first, second]
        XCTAssertEqual(tokens, ["access-2", "access-2"])
        XCTAssertEqual(recorder.requests.count, 1)
    }

    func testAnUnusableRefreshTokenSignsThePersonOut() async throws {
        let store = FoodPhotoMemoryKeyStore()
        let recorder = Recorder()
        let account = makeAccount(store: store, recorder: recorder) { _ in (Data(#"{"error":"invalid_grant"}"#.utf8), 400) }
        XCTAssertTrue(store.save(apiKey: try XCTUnwrap(makeSession(expiresIn: -10, now: now).encoded())))
        do {
            _ = try await account.accessToken()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FoodPhotoEngineError, .chatGPT(.signInAgain))
        }
        XCTAssertNil(store.apiKey())
        do {
            _ = try await account.accessToken()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FoodPhotoEngineError, .chatGPT(.signedOut))
        }
    }

    func testATemporaryFailureKeepsTheSession() async throws {
        let store = FoodPhotoMemoryKeyStore()
        let recorder = Recorder()
        let account = makeAccount(store: store, recorder: recorder) { _ in (Data(), 503) }
        XCTAssertTrue(store.save(apiKey: try XCTUnwrap(makeSession(expiresIn: -10, now: now).encoded())))
        do {
            _ = try await account.accessToken()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FoodPhotoEngineError, .chatGPT(.temporarilyUnavailable))
        }
        XCTAssertNotNil(store.apiKey())
    }

    func testASessionWithoutThePlanScopeIsNotUsed() async throws {
        let store = FoodPhotoMemoryKeyStore()
        var session = makeSession(expiresIn: 3600, now: now)
        session.scopes = ["openid"]
        XCTAssertTrue(store.save(apiKey: try XCTUnwrap(session.encoded())))
        let account = makeAccount(store: store, recorder: Recorder()) { _ in (self.refreshed, 200) }
        do {
            _ = try await account.accessToken()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FoodPhotoEngineError, .chatGPT(.planUsageOff))
        }
    }

    func testSigningOutRevokesTheRefreshToken() async throws {
        let store = FoodPhotoMemoryKeyStore()
        let recorder = Recorder()
        let account = makeAccount(store: store, recorder: recorder) { _ in (Data(), 200) }
        XCTAssertTrue(store.save(apiKey: try XCTUnwrap(makeSession(expiresIn: 3600, now: now).encoded())))
        let confirmed = await account.signOut()
        XCTAssertTrue(confirmed)
        let request = try XCTUnwrap(recorder.requests.first)
        XCTAssertEqual(request.url?.absoluteString, ChatGPTAuth.revocationURL)
        XCTAssertEqual(body(request), "token=refresh-1&token_type_hint=refresh_token&client_id=client-abc")
        XCTAssertNil(store.apiKey())
    }

    func testSigningOutIsReportedWhenTheRevocationIsRefused() async throws {
        let store = FoodPhotoMemoryKeyStore()
        let recorder = Recorder()
        let account = makeAccount(store: store, recorder: recorder) { _ in (Data(), 400) }
        XCTAssertTrue(store.save(apiKey: try XCTUnwrap(makeSession(expiresIn: 3600, now: now).encoded())))
        let confirmed = await account.signOut()
        XCTAssertFalse(confirmed)
        XCTAssertEqual(recorder.requests.count, 1)
        XCTAssertNil(store.apiKey())
        let again = await account.signOut()
        XCTAssertTrue(again)
    }

    /// Lets a stubbed request wait until the test lets it go, so that a refresh can be caught on the wire.
    private final class Gate {
        private let lock = NSLock()
        private var waiting: CheckedContinuation<Void, Never>?
        private var isOpen = false

        func wait() async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lock.lock()
                if isOpen {
                    lock.unlock()
                    continuation.resume()
                } else {
                    waiting = continuation
                    lock.unlock()
                }
            }
        }

        func open() {
            lock.lock()
            isOpen = true
            let continuation = waiting
            waiting = nil
            lock.unlock()
            continuation?.resume()
        }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0 ..< 300 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("timed out")
    }

    private func gatedAccount(store: FoodPhotoMemoryKeyStore, recorder: Recorder, gate: Gate) -> ChatGPTAccount {
        let now = self.now
        return ChatGPTAccount(store: { store }, transport: { request in
            recorder.add(request)
            if request.url?.absoluteString == ChatGPTAuth.tokenURL {
                await gate.wait()
                return (self.refreshed, 200)
            }
            return (Data(), 200)
        }, now: { now })
    }

    /// A refresh that is on the wire when the person signs out must not put the session back, and the refresh token it brings
    /// is revoked as well.
    func testASignOutDuringARefreshIsNotUndoneByTheLateAnswer() async throws {
        let store = FoodPhotoMemoryKeyStore()
        let recorder = Recorder()
        let gate = Gate()
        let account = gatedAccount(store: store, recorder: recorder, gate: gate)
        XCTAssertTrue(store.save(apiKey: try XCTUnwrap(makeSession(expiresIn: 10, now: now).encoded())))
        let refresh = Task { try await account.accessToken() }
        try await waitUntil { recorder.requests.count == 1 }

        let confirmed = await account.signOut()
        XCTAssertTrue(confirmed)
        XCTAssertNil(store.apiKey())
        gate.open()
        do {
            _ = try await refresh.value
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FoodPhotoEngineError, .chatGPT(.signedOut))
        }
        XCTAssertNil(store.apiKey())
        let revoked = recorder.requests.filter { $0.url?.absoluteString == ChatGPTAuth.revocationURL }.map { body($0) }
        XCTAssertEqual(revoked, ["token=refresh-1&token_type_hint=refresh_token&client_id=client-abc",
                                 "token=refresh-2&token_type_hint=refresh_token&client_id=client-abc"])
    }

    /// The same for a new sign-in: the answer to the old session's refresh must not overwrite the new session.
    func testANewSignInIsNotOverwrittenByAnOlderRefreshAnswer() async throws {
        let store = FoodPhotoMemoryKeyStore()
        let recorder = Recorder()
        let gate = Gate()
        let account = gatedAccount(store: store, recorder: recorder, gate: gate)
        XCTAssertTrue(store.save(apiKey: try XCTUnwrap(makeSession(expiresIn: 10, now: now).encoded())))
        let refresh = Task { try await account.accessToken() }
        try await waitUntil { recorder.requests.count == 1 }

        var signedInAgain = makeSession(expiresIn: 3600, now: now)
        signedInAgain.accessToken = "access-9"
        signedInAgain.refreshToken = "refresh-9"
        let saved = await account.save(signedInAgain)
        XCTAssertTrue(saved)
        gate.open()
        do {
            _ = try await refresh.value
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FoodPhotoEngineError, .chatGPT(.signedOut))
        }
        let kept = try XCTUnwrap(ChatGPTSession.decode(try XCTUnwrap(store.apiKey())))
        XCTAssertEqual(kept.accessToken, "access-9")
        XCTAssertEqual(kept.refreshToken, "refresh-9")
        let token = try await account.accessToken()
        XCTAssertEqual(token, "access-9")
    }

    // MARK: The engine, with a stubbed network

    private final class StubProtocol: URLProtocol {
        static var responder: ((URLRequest) -> (Int, Data))?
        static var requests: [URLRequest] = []

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            StubProtocol.requests.append(request)
            let (status, data) = StubProtocol.responder?(request) ?? (500, Data())
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/event-stream"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private func engine(store: FoodPhotoMemoryKeyStore, account: ChatGPTAccount) -> FoodPhotoCloudEngine {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return FoodPhotoCloudEngine(provider: .chatGPT, keys: store, model: "gpt-test", customBase: "", session: URLSession(configuration: configuration), chatGPT: account)
    }

    private let input = FoodPhotoEngineInput(jpeg: Data([1, 2, 3]), labels: [], volumeMl: 400, hint: "pasta", languageCode: "en")

    func testTheEngineReadsAStreamedAnswer() async throws {
        let store = FoodPhotoMemoryKeyStore()
        XCTAssertTrue(store.save(apiKey: try XCTUnwrap(makeSession(expiresIn: 3600, now: now).encoded())))
        let account = makeAccount(store: store, recorder: Recorder()) { _ in (self.refreshed, 200) }
        StubProtocol.requests = []
        let lines = try stream([
            ["type": "response.output_text.delta", "delta": answerJSON],
            ["type": "response.completed", "response": [:]]
        ])
        StubProtocol.responder = { _ in (200, Data((lines.joined(separator: "\n\n") + "\n\n").utf8)) }
        let list = try await engine(store: store, account: account).identify(input)
        XCTAssertEqual(list.items.map(\.name), ["rice", "egg"])
        let request = try XCTUnwrap(StubProtocol.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(request.value(forHTTPHeaderField: "authorization"), "Bearer access-1")
    }

    func testTheEngineRefreshesOnceAfterA401() async throws {
        let store = FoodPhotoMemoryKeyStore()
        XCTAssertTrue(store.save(apiKey: try XCTUnwrap(makeSession(expiresIn: 3600, now: now).encoded())))
        let recorder = Recorder()
        let account = makeAccount(store: store, recorder: recorder) { _ in (self.refreshed, 200) }
        StubProtocol.requests = []
        let lines = try stream([
            ["type": "response.output_text.delta", "delta": answerJSON],
            ["type": "response.completed", "response": [:]]
        ])
        StubProtocol.responder = { request in
            if request.value(forHTTPHeaderField: "authorization") == "Bearer access-1" { return (401, Data(#"{"error":{"code":"x"}}"#.utf8)) }
            return (200, Data((lines.joined(separator: "\n\n") + "\n\n").utf8))
        }
        let list = try await engine(store: store, account: account).identify(input)
        XCTAssertEqual(list.items.count, 2)
        XCTAssertEqual(StubProtocol.requests.map { $0.value(forHTTPHeaderField: "authorization") }, ["Bearer access-1", "Bearer access-2"])
        XCTAssertEqual(recorder.requests.count, 1)
    }

    func testTheEngineNamesAUsageLimit() async throws {
        let store = FoodPhotoMemoryKeyStore()
        XCTAssertTrue(store.save(apiKey: try XCTUnwrap(makeSession(expiresIn: 3600, now: now).encoded())))
        let account = makeAccount(store: store, recorder: Recorder()) { _ in (self.refreshed, 200) }
        StubProtocol.requests = []
        StubProtocol.responder = { _ in (429, Data(#"{"error":{"code":"subscription_sharing_usage_limit_exceeded","message":"limit"}}"#.utf8)) }
        do {
            _ = try await engine(store: store, account: account).identify(input)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FoodPhotoEngineError, .chatGPT(.usageLimit))
        }
        XCTAssertEqual(StubProtocol.requests.count, 1)
    }

    func testTheEngineNeedsASignIn() async throws {
        let store = FoodPhotoMemoryKeyStore()
        let account = makeAccount(store: store, recorder: Recorder()) { _ in (self.refreshed, 200) }
        do {
            _ = try await engine(store: store, account: account).identify(input)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FoodPhotoEngineError, .chatGPT(.signedOut))
        }
    }

    // MARK: The loopback listener (on 127.0.0.1, no network)

    private func exchange(port: UInt16, request: String) async -> String {
        let finished = expectation(description: "response \(request.prefix(20))")
        finished.assertForOverFulfill = false
        var received = Data()
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        connection.stateUpdateHandler = { state in
            guard case .ready = state else { return }
            connection.send(content: Data(request.utf8), completion: .contentProcessed { _ in })
            func receiveMore() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                    if let data = data { received.append(data) }
                    if isComplete || error != nil {
                        finished.fulfill()
                    } else {
                        receiveMore()
                    }
                }
            }
            receiveMore()
        }
        connection.start(queue: .global())
        await fulfillment(of: [finished], timeout: 10)
        connection.cancel()
        return String(decoding: received, as: UTF8.self)
    }

    func testTheListenerReportsTheCallbackAndIgnoresOtherPaths() async throws {
        let callbackSeen = expectation(description: "callback")
        callbackSeen.assertForOverFulfill = false
        var seen: [ChatGPTCallback] = []
        let server = ChatGPTLoopbackServer { callback in
            seen.append(callback)
            callbackSeen.fulfill()
        }
        let port = try await server.start(preferred: 0)
        defer { server.stop() }
        XCTAssertGreaterThan(port, 0)

        let icon = await exchange(port: port, request: "GET /favicon.ico HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
        XCTAssertTrue(icon.hasPrefix("HTTP/1.1 404"), icon)
        XCTAssertTrue(seen.isEmpty)

        let page = await exchange(port: port, request: "GET /auth/callback?code=abc&state=s-1&client_id=client-abc HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
        XCTAssertTrue(page.hasPrefix("HTTP/1.1 200 OK"), page)
        XCTAssertTrue(page.contains("text/html"), page)
        await fulfillment(of: [callbackSeen], timeout: 10)
        XCTAssertEqual(seen, [ChatGPTCallback(code: "abc", state: "s-1", scope: nil, clientID: "client-abc", error: nil, errorDescription: nil)])
    }

    func testTheCallbackWaiterAnswersOnlyOnce() async throws {
        let waiter = ChatGPTCallbackWaiter()
        // A result that comes before anyone waits is kept.
        waiter.finish(.success(ChatGPTCallback(code: "first", state: nil, scope: nil, clientID: nil, error: nil, errorDescription: nil)))
        waiter.finish(.failure(ChatGPTSignInError.cancelled))
        let early = try await waiter.wait()
        XCTAssertEqual(early.code, "first")

        let later = ChatGPTCallbackWaiter()
        let task = Task { try await later.wait() }
        try await Task.sleep(nanoseconds: 100_000_000)
        later.finish(.failure(ChatGPTSignInError.timedOut))
        later.finish(.success(ChatGPTCallback(code: "late", state: nil, scope: nil, clientID: nil, error: nil, errorDescription: nil)))
        do {
            _ = try await task.value
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? ChatGPTSignInError, .timedOut)
        }
    }

    // MARK: Helpers

    private func jwksText(kid: String) -> String {
        #"{"keys":[{"kty":"RSA","kid":"\#(kid)","alg":"RS256","use":"sig","n":"\#(modulus)","e":"AQAB"}]}"#
    }
}
