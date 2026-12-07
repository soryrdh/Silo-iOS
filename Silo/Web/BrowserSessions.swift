import Foundation
import UIKit
import WebKit

/// Keeps each book’s browsing session alive after its screen closes, so
/// coming back to a book lands on the page it was left on, with its history
/// and scroll position, instead of starting over at the home page.
///
/// A session is only thrown away when the book’s data is cleared, the book is
/// deleted or its settings change, because each of those needs a fresh web
/// view. Releasing one never loses the page: `SiloStore` remembers it.
final class BrowserSessions {
    /// Live web views kept in memory. Older ones are released when the cap is
    /// reached or the phone is short of memory; reopening one resumes at the
    /// page it was on.
    static let capacity = 4

    private var models: [UUID: BrowserModel] = [:]
    /// Oldest first, so the front of the list is the one to release.
    private var order: [UUID] = []
    private var memoryWarning: NSObjectProtocol?

    weak var store: SiloStore?

    init() {
        memoryWarning = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil, queue: .main) { [weak self] _ in
                self?.trim(keeping: 1)
            }
    }

    deinit {
        if let memoryWarning {
            NotificationCenter.default.removeObserver(memoryWarning)
        }
    }

    /// The live web view for a book, made on first use. A `startURL` opens
    /// that link in the running session rather than replacing it.
    func model(for silo: Silo, startURL: String?) -> BrowserModel {
        if let existing = models[silo.id] {
            touch(silo.id)
            if let startURL { existing.open(startURL) }
            return existing
        }
        // Fail closed: a book never falls back to the app-wide default store,
        // which would be one cookie jar for every book. Without the shelf it gets
        // a store of its own that is thrown away with the web view.
        let dataStore = store?.dataStore(for: silo) ?? WKWebsiteDataStore.nonPersistent()
        let model = BrowserModel(silo: silo, dataStore: dataStore, startURL: startURL)
        model.waitForStore = { [weak store] done in
            guard let store else {
                done()
                return
            }
            store.whenStoreReady(for: silo, completion: done)
        }
        let id = silo.id
        // Remembered as pages settle, so a book survives even a force quit.
        model.onPageSettled = { [weak self] url in
            self?.store?.rememberPage(url, for: id)
        }
        models[id] = model
        order.append(id)
        trim()
        return model
    }

    /// Whether a book has a live web view, so a store behind one is never let go.
    func isOpen(_ id: UUID) -> Bool { models[id] != nil }

    /// Ends a book’s session. The caller either clears the book’s data or has
    /// already remembered where the page was.
    func discard(_ id: UUID) {
        guard let model = models.removeValue(forKey: id) else { return }
        order.removeAll { $0 == id }
        // Stop the network work before the view is released; the view itself
        // is still on screen if the user cleared data from inside the book.
        model.stop()
    }

    /// Releases sessions beyond `count`, oldest first.
    func trim(keeping count: Int = BrowserSessions.capacity) {
        while order.count > count {
            let id = order[0]
            if let model = models[id] {
                store?.rememberPage(model.currentURL, for: id)
            }
            discard(id)
        }
    }

    private func touch(_ id: UUID) {
        order.removeAll { $0 == id }
        order.append(id)
    }
}
