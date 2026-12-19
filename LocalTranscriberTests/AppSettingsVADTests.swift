import XCTest

@testable import LocalTranscriber

@MainActor
final class AppSettingsVADTests: XCTestCase {
    func testUnsetVADFallsBackToConfiguredDefaultAndStoredUserValueWins() throws {
        let suiteName = "AppSettingsVADTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let disabledByDefault = AppConfig(dictionary: ["VADEnabledByDefault": false])

        XCTAssertFalse(AppSettings(config: disabledByDefault, defaults: defaults).vadEnabled)

        defaults.set(true, forKey: "vadEnabled")
        XCTAssertTrue(AppSettings(config: disabledByDefault, defaults: defaults).vadEnabled)

        defaults.set(false, forKey: "vadEnabled")
        XCTAssertFalse(
            AppSettings(config: AppConfig(dictionary: ["VADEnabledByDefault": true]), defaults: defaults).vadEnabled)
    }
}
