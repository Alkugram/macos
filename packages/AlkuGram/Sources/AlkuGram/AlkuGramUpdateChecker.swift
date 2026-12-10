import Foundation
import AppKit
import SwiftSignalKit

/// AlkuGram: asks the AlkuGram service which macOS build is current (`/v1/app/latest?platform=macos`, published from
/// the admin panel) and offers the download when this install is older. Checked on launch and when the app becomes
/// active, at most every few hours; "Later" hides the offer for that build for a day; a build older than `min_build`
/// gets the offer every time. Releases are published by ~/.alkugram-scripts/release.sh macos, which also signs the
/// Sparkle appcast the in-app updater reads (SUFeedURL, push.alkugram.lol/shop/macos/versions.xml).
public final class AlkuGramUpdateChecker {
    public static let shared = AlkuGramUpdateChecker()

    private static let lastCheckKey = "alkugram.update.lastCheck"
    private static let postponedBuildKey = "alkugram.update.postponedBuild"
    private static let postponedUntilKey = "alkugram.update.postponedUntil"
    private static let checkInterval: Double = 4 * 60 * 60

    private let requestDisposable = MetaDisposable()
    private var activeObserver: NSObjectProtocol?

    public static var currentBuild: Int {
        return Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
    }

    public func setup() {
        guard self.activeObserver == nil else { return }
        self.activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main, using: { [weak self] _ in
            self?.check(force: false)
        })
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: { [weak self] in
            self?.check(force: false)
        })
    }

    /// `force`: from the settings row: ignores the interval and "Later", and says when there is nothing new.
    public func check(force: Bool) {
        let now = Date().timeIntervalSince1970
        if !force && now - UserDefaults.standard.double(forKey: AlkuGramUpdateChecker.lastCheckKey) < AlkuGramUpdateChecker.checkInterval {
            return
        }
        self.requestDisposable.set((alkuGramServiceRequest("GET", "/v1/app/latest?platform=macos") |> deliverOnMainQueue).start(next: { [weak self] result in
            UserDefaults.standard.set(now, forKey: AlkuGramUpdateChecker.lastCheckKey)
            let build = (result["build"] as? NSNumber)?.intValue ?? 0
            let minBuild = (result["min_build"] as? NSNumber)?.intValue ?? 0
            let url = result["url"] as? String ?? ""
            let notes = result["notes"] as? String ?? ""
            guard build > AlkuGramUpdateChecker.currentBuild, !url.isEmpty else {
                if force { self?.presentUpToDate() }
                return
            }
            let required = AlkuGramUpdateChecker.currentBuild < minBuild
            if !required && !force {
                let postponedBuild = UserDefaults.standard.integer(forKey: AlkuGramUpdateChecker.postponedBuildKey)
                let postponedUntil = UserDefaults.standard.double(forKey: AlkuGramUpdateChecker.postponedUntilKey)
                if postponedBuild == build && now < postponedUntil {
                    return
                }
            }
            self?.present(build: build, url: url, notes: notes, required: required)
        }, error: { [weak self] _ in
            if force { self?.presentUpToDate() }
        }))
    }

    private func presentUpToDate() {
        let alert = NSAlert()
        alert.messageText = alkuL("Обновлений нет", "No Updates")
        alert.informativeText = alkuL("У вас последняя сборка для Mac (\(AlkuGramUpdateChecker.currentBuild)).", "You have the latest Mac build (\(AlkuGramUpdateChecker.currentBuild)).")
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func present(build: Int, url: String, notes: String, required: Bool) {
        let alert = NSAlert()
        alert.messageText = alkuL("Доступно обновление", "Update Available")
        var text = alkuL("Вышла сборка \(build), у вас \(AlkuGramUpdateChecker.currentBuild).", "Build \(build) is out, you have \(AlkuGramUpdateChecker.currentBuild).")
        if !notes.isEmpty {
            text += "\n\n" + notes
        }
        if required {
            text += "\n\n" + alkuL("Эта версия больше не поддерживается — обновитесь.", "This version is no longer supported — please update.")
        }
        alert.informativeText = text
        alert.addButton(withTitle: alkuL("Скачать", "Download"))
        if !required {
            alert.addButton(withTitle: alkuL("Позже", "Later"))
        }
        if alert.runModal() == .alertFirstButtonReturn {
            if let link = URL(string: url) {
                NSWorkspace.shared.open(link)
            }
        } else {
            UserDefaults.standard.set(build, forKey: AlkuGramUpdateChecker.postponedBuildKey)
            UserDefaults.standard.set(Date().timeIntervalSince1970 + 24 * 60 * 60, forKey: AlkuGramUpdateChecker.postponedUntilKey)
        }
    }
}
