import Foundation
import AppKit
import SwiftSignalKit

/// AlkuGram: the anonymous usage check-in the iOS and Android apps send (`/v1/stats/ping`), so the admin panel counts
/// Mac installs too. Sends only the random install id of this Mac, the build, "macOS <version>", the Mac model, the
/// language and the number of logged-in accounts: never Telegram ids, usernames or phone numbers. The service tells
/// the platform by the "macOS" prefix of `os`. Sent on launch and when the app becomes active, at most every 3 hours.
public final class AlkuGramStatsPinger {
    public static let shared = AlkuGramStatsPinger()

    private static let lastPingKey = "alkugram.statsLastPing"
    private static let pingInterval: Double = 3 * 60 * 60

    private let disposable = MetaDisposable()
    private var activeObserver: NSObjectProtocol?
    private var accountsCount: () -> Int = { 0 }

    public func setup(accountsCount: @escaping () -> Int) {
        self.accountsCount = accountsCount
        guard self.activeObserver == nil else { return }
        self.activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main, using: { [weak self] _ in
            self?.ping()
        })
        // The accounts are not open yet right at launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10.0, execute: { [weak self] in
            self?.ping()
        })
    }

    private func ping() {
        let now = Date().timeIntervalSince1970
        if now - UserDefaults.standard.double(forKey: AlkuGramStatsPinger.lastPingKey) < AlkuGramStatsPinger.pingInterval {
            return
        }
        let info = Bundle.main.infoDictionary
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var osVersion = "\(version.majorVersion).\(version.minorVersion)"
        if version.patchVersion > 0 {
            osVersion += ".\(version.patchVersion)"
        }
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let body: [String: Any] = [
            "install_id": alkuGramInstallId,
            "version": info?["CFBundleShortVersionString"] as? String ?? "",
            "build": info?["CFBundleVersion"] as? String ?? "",
            "os": "macOS \(osVersion)",
            "device": String(cString: model),
            "lang": Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "",
            "accounts": self.accountsCount()
        ]
        self.disposable.set(alkuGramServiceRequest("POST", "/v1/stats/ping", body: body).start(next: { _ in
            UserDefaults.standard.set(now, forKey: AlkuGramStatsPinger.lastPingKey)
        }))
    }
}
