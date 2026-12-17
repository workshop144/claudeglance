import XCTest
@testable import ClaudeGlance

private final class SecondaryClaudeMockProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class MultiAccountClaudeTests: XCTestCase {

    private func makeMockSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SecondaryClaudeMockProtocol.self]
        return URLSession(configuration: config)
    }

    override func tearDown() {
        SecondaryClaudeMockProtocol.handler = nil
        super.tearDown()
    }

    // MARK: - Keychain & OAuth isolation

    func testPrimaryAndSecondaryUseDistinctKeychainServices() {
        XCTAssertEqual(OAuthConfig.keychainService, "ClaudeGlance-credentials")
        XCTAssertEqual(OAuthConfig.secondaryKeychainService, "ClaudeGlance-credentials-secondary")
        XCTAssertNotEqual(OAuthConfig.keychainService, OAuthConfig.secondaryKeychainService)
        XCTAssertEqual(OAuthLoginService.shared.keychainServiceName, OAuthConfig.keychainService)
        XCTAssertEqual(OAuthLoginService.secondary.keychainServiceName, OAuthConfig.secondaryKeychainService)
    }

    @MainActor
    func testIsolatedOAuthInstancesDoNotInterfereOnSignOut() async throws {
        var primaryBox: StoredCredentials? = StoredCredentials(
            accessToken: "primary-access",
            refreshToken: "primary-refresh",
            expiresAt: Date().addingTimeInterval(3600).timeIntervalSince1970
        )
        var secondaryBox: StoredCredentials? = StoredCredentials(
            accessToken: "secondary-access",
            refreshToken: "secondary-refresh",
            expiresAt: Date().addingTimeInterval(3600).timeIntervalSince1970
        )

        let primary = OAuthLoginService(
            testStore: CredentialStore(
                load: { primaryBox },
                save: { primaryBox = $0 },
                delete: { primaryBox = nil }
            ),
            urlSession: makeMockSession(),
            keychainService: OAuthConfig.keychainService
        )
        let secondary = OAuthLoginService(
            testStore: CredentialStore(
                load: { secondaryBox },
                save: { secondaryBox = $0 },
                delete: { secondaryBox = nil }
            ),
            urlSession: makeMockSession(),
            keychainService: OAuthConfig.secondaryKeychainService
        )

        let pToken = try await primary.validAccessToken()
        let sToken = try await secondary.validAccessToken()
        XCTAssertEqual(pToken, "primary-access")
        XCTAssertEqual(sToken, "secondary-access")

        secondary.signOut()

        XCTAssertFalse(secondary.isSignedIn)
        XCTAssertTrue(primary.isSignedIn)
        XCTAssertEqual(primaryBox?.accessToken, "primary-access")
        XCTAssertNil(secondaryBox)
        let stillPrimary = try await primary.validAccessToken()
        XCTAssertEqual(stillPrimary, "primary-access")
    }

    // MARK: - Snapshot & Extra Usage mapping

    func testSecondaryClaudeSnapshotMapsWindowsSonnetAndExtraUsage() throws {
        let json = """
        {
          "five_hour": { "utilization": 28.4, "resets_at": "2026-12-18T02:00:00+00:00" },
          "seven_day": { "utilization": 41.9, "resets_at": "2026-12-24T14:00:00+00:00" },
          "seven_day_sonnet": { "utilization": 15.0, "resets_at": null },
          "extra_usage": {
            "is_enabled": true,
            "utilization": 12.0,
            "used_credits": 600,
            "monthly_limit": 5000
          }
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(OAuthUsageResponse.self, from: json)
        let now = Date(timeIntervalSince1970: 1_797_552_000)

        let (snapshot, extra) = secondaryClaudeSnapshot(from: decoded, now: now)

        XCTAssertEqual(snapshot.provider, .claudeSecondary)
        XCTAssertEqual(snapshot.fiveHour?.utilization, 28)
        XCTAssertEqual(snapshot.sevenDay?.utilization, 41)
        XCTAssertNotNil(snapshot.fiveHour?.resetAt)
        XCTAssertNotNil(snapshot.sevenDay?.resetAt)
        XCTAssertEqual(snapshot.secondaryBucket?.label, "Sonnet")
        XCTAssertEqual(snapshot.secondaryBucket?.utilization, 15)
        XCTAssertEqual(snapshot.pillUtilization, 41)
        XCTAssertEqual(extra, SecondaryClaudeExtraUsage(isEnabled: true, utilization: 12, usedCents: 600, limitCents: 5000))
    }

    func testSecondaryClaudeServiceFetchesWithBearerToken() async throws {
        let box = StoredCredentials(
            accessToken: "sec-tok-123",
            refreshToken: "sec-ref-123",
            expiresAt: Date().addingTimeInterval(3600).timeIntervalSince1970
        )
        let session = makeMockSession()
        let auth = OAuthLoginService(
            testStore: CredentialStore(load: { box }, save: { _ in }, delete: {}),
            urlSession: session,
            keychainService: OAuthConfig.secondaryKeychainService
        )

        var capturedAuthHeader: String?
        var capturedBetaHeader: String?
        SecondaryClaudeMockProtocol.handler = { req in
            capturedAuthHeader = req.value(forHTTPHeaderField: "Authorization")
            capturedBetaHeader = req.value(forHTTPHeaderField: "anthropic-beta")
            let body = #"{"five_hour":{"utilization":22,"resets_at":"2026-12-18T02:00:00+00:00"},"seven_day":{"utilization":35,"resets_at":"2026-12-24T14:00:00+00:00"}}"#.data(using: .utf8)!
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, body)
        }

        let service = SecondaryClaudeUsageService(auth: auth, urlSession: session)
        let response = try await service.fetchOAuthUsage(accessToken: try await auth.validAccessToken())

        XCTAssertEqual(capturedAuthHeader, "Bearer sec-tok-123")
        XCTAssertEqual(capturedBetaHeader, "oauth-2025-04-20")
        XCTAssertEqual(Int(response.fiveHour?.utilization ?? -1), 22)
        XCTAssertEqual(Int(response.sevenDay?.utilization ?? -1), 35)
    }

    func testSecondaryClaudeServicePropagates429RetryAfter() async {
        let session = makeMockSession()
        SecondaryClaudeMockProtocol.handler = { req in
            let resp = HTTPURLResponse(
                url: req.url!,
                statusCode: 429,
                httpVersion: nil,
                headerFields: ["Retry-After": "180"]
            )!
            return (resp, Data("rate limited".utf8))
        }
        let auth = OAuthLoginService(
            testStore: CredentialStore(load: { nil }, save: { _ in }, delete: {}),
            urlSession: session
        )
        let service = SecondaryClaudeUsageService(auth: auth, urlSession: session)

        do {
            _ = try await service.fetchOAuthUsage(accessToken: "any-token")
            XCTFail("Expected HTTP 429 error")
        } catch let error as NSError {
            XCTAssertTrue(isRateLimitError(error))
            XCTAssertEqual(error.userInfo["Retry-After"] as? String, "180")
            XCTAssertEqual(usageRetryDelay(retryAfter: error.userInfo["Retry-After"] as? String), 180)
        }
    }

    // MARK: - Headroom score & ranking

    func testHeadroomScoreCalculation() {
        XCTAssertEqual(headroomScore(fiveHour: 20, sevenDay: 35), 65)
        XCTAssertEqual(headroomScore(fiveHour: 88, sevenDay: 40), 12)
        XCTAssertEqual(headroomScore(fiveHour: nil, sevenDay: 60), 40)
        XCTAssertEqual(headroomScore(fiveHour: 100, sevenDay: 20), 0)
        XCTAssertEqual(headroomScore(fiveHour: nil, sevenDay: nil), 100)
        XCTAssertEqual(headroomScore(fiveHour: 120, sevenDay: 10), 0)
    }

    func testRankedAccountHeadroomSortsHighestFirstWithStableTieBreaks() {
        let rows = [
            AccountHeadroomRow(provider: .claude, label: "Claude", fiveHour: 100, sevenDay: 100, isPrimary: true),
            AccountHeadroomRow(provider: .gemini, label: "Gemini", fiveHour: 45, sevenDay: 20),
            AccountHeadroomRow(provider: .claudeSecondary, label: "Work", fiveHour: 15, sevenDay: 30)
        ]

        let ranked = rankedAccountHeadroom(rows)
        XCTAssertEqual(ranked.map(\.provider), [.claudeSecondary, .gemini, .claude])
        XCTAssertEqual(ranked.map(\.headroom), [70, 55, 0])

        // Equal headroom prefers primary Claude first.
        let tied = rankedAccountHeadroom([
            AccountHeadroomRow(provider: .claudeSecondary, label: "Work", fiveHour: 20, sevenDay: 20),
            AccountHeadroomRow(provider: .claude, label: "Claude", fiveHour: 20, sevenDay: 20, isPrimary: true)
        ])
        XCTAssertEqual(tied.map(\.provider), [.claude, .claudeSecondary])
    }

    // MARK: - Slots, labels, notifications, settings migration

    func testFallbackSlotRoundTripAndNormalizationForSecondaryClaude() throws {
        var settings = AppSettings()
        settings.secondaryFallbackSlot = .claudeSecondary
        settings.tertiaryFallbackSlot = .gemini
        settings.secondaryClaudeName = "Work"

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(decoded.secondaryFallbackSlot, .claudeSecondary)
        XCTAssertEqual(decoded.tertiaryFallbackSlot, .gemini)
        XCTAssertEqual(decoded.secondaryClaudeName, "Work")

        // Dedup prevents placing claudeSecondary in both slots.
        let dedup = normalizedFallbackSlots(secondary: .claudeSecondary, tertiary: .claudeSecondary)
        XCTAssertEqual(dedup.secondary, .claudeSecondary)
        XCTAssertNil(dedup.tertiary)
    }

    func testLegacySettingsDecodeDefaultsSecondaryClaudeName() throws {
        let legacy = #"{"secondaryFallbackSlot":"gemini","tertiaryFallbackSlot":"none"}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacy)
        XCTAssertEqual(decoded.secondaryClaudeName, "Claude 2")
        XCTAssertEqual(resolvedSecondaryClaudeLabel("   "), "Claude 2")
        XCTAssertEqual(resolvedSecondaryClaudeLabel("  Work  "), "Work")
    }

    func testNotificationsUseCustomAccountNamesWhenProvided() {
        let activated = fallbackActivatedNotification(
            upstream: .claude,
            fallback: .claudeSecondary,
            window: "weekly",
            utilization: 100,
            upstreamName: "Claude",
            fallbackName: "Work"
        )
        XCTAssertEqual(activated.title, "Claude weekly limit reached (100%)")
        XCTAssertEqual(activated.body, "Showing Work quota alongside Claude in your menu bar.")

        let critical = claudeUsageAlertNotification(
            alert: .critical,
            usage: 95,
            secondaryFallback: .claudeSecondary,
            secondaryName: "Work"
        )
        XCTAssertTrue(critical.isCritical)
        XCTAssertTrue(critical.body.contains("Work is configured as your fallback."))
    }
}
