import Foundation
import SwiftSignalKit

/// AlkuGram: the AlkuGram service (the same one the iOS and Android apps use): releases, crash reports.
public let alkuGramServiceBaseUrl = "https://push.alkugram.lol/shop"

public func alkuGramServiceRequest(_ method: String, _ path: String, body: [String: Any]? = nil) -> Signal<[String: Any], String> {
    return Signal { subscriber in
        guard let url = URL(string: alkuGramServiceBaseUrl + path) else {
            subscriber.putError("bad url")
            return EmptyDisposable
        }
        var request = URLRequest(url: url, timeoutInterval: 20.0)
        request.httpMethod = method
        if let body, let data = try? JSONSerialization.data(withJSONObject: body) {
            request.httpBody = data
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let task = URLSession.shared.dataTask(with: request, completionHandler: { data, response, error in
            if let error {
                subscriber.putError(error.localizedDescription)
                return
            }
            let object = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
            if let status = (response as? HTTPURLResponse)?.statusCode, status >= 400 {
                subscriber.putError((object["detail"] as? String) ?? "HTTP \(status)")
                return
            }
            subscriber.putNext(object)
            subscriber.putCompletion()
        })
        task.resume()
        return ActionDisposable {
            task.cancel()
        }
    }
}

/// A random id of this Mac's install (no account data), so the admin panel can tell installs apart.
public var alkuGramInstallId: String {
    let key = "alkugram.installId"
    if let stored = UserDefaults.standard.string(forKey: key), !stored.isEmpty {
        return stored
    }
    let value = UUID().uuidString.lowercased()
    UserDefaults.standard.set(value, forKey: key)
    return value
}
