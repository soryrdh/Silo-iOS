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
            addOrder(silo.id)
            if let startURL {
                // A session never switches stores, so a link for a copy of the
                // book that browses somewhere else is not opened here: the book
                // is opened again below, in the store this copy names. Where
                // the running view really is: the shelf's copy of the book may
                // have moved on since the session opened.
                var running = silo
                running.storageID = store?.openStore(for: silo.id) ?? silo.storageID
                var taken = false
                existing.open(startURL,
                              ifStoredAs: running.storageID,
                              memoryOnly: silo.isEphemeral) {
                    taken = true
                }
                if taken {
                    // The view is built again on the store this copy names. The
                    // old one is stopped so it cannot finish a page in the store
                    // this book has left, and is let go of only once the screen
                    // that showed it has moved on.
                    existing.stop()
                    setAside(existing)
                    forget(silo.id)
                    store?.pinStore(silo.storageID, for: silo.id)
                } else {
                    addOrder(silo.id)
                    return existing
                }
            } else {
                return existing
            }
        }
        // Fail closed: a book never falls back to the app-wide default store,
        // which would be one cookie jar for every book. Without the shelf it gets
        // a store of its own that is thrown away with the web view.
        let dataStore = store?.dataStore(for: silo) ?? WKWebsiteDataStore.nonPersistent()
        let identifier = silo.storageID
        let model = BrowserModel(silo: silo, dataStore: dataStore, startURL: startURL)
        // The exact store this view is in: it waits for that store's wipe, and
        // never for one the shelf names later.
        var opened = silo
        opened.storageID = identifier
        model.waitForStore = { [weak store] done in
            guard let store else {
                done()
                return
            }
            store.whenStoreReady(for: opened, completion: done)
        }
        let id = silo.id
        // The store this view is in is the store this book browses in until the
        // session ends, whatever the editor does to the book meanwhile.
        store?.pinStore(identifier, for: id)
        // Remembered as pages settle, so a book survives even a force quit.
        model.onPageSettled = { [weak self, weak model] url in
            self?.store?.rememberPage(url, for: id)
            // The page goes into this Cellu's history with the title it gave
            // itself, so the list reads as places rather than as addresses.
            self?.store?.recordVisit(url, title: model?.pageTitle ?? "", for: silo)
        }
        models[id] = model
        addOrder(id)
        store?.openBook(id)
        trim()
        return model
    }

    /// Drops the session's hold on a book whose view is being replaced, without
    /// marking it closed on the shelf: the new view opens a moment later.
    private func forget(_ id: UUID) {
        models.removeValue(forKey: id)
        order.removeAll { $0 == id }
    }

    /// Ends a book’s session. The caller either clears the book’s data or has
    /// already remembered where the page was.
    func discard(_ id: UUID) {
        store?.closeBook(id)
        guard let model = models.removeValue(forKey: id) else { return }
        order.removeAll { $0 == id }
        // Stop the network work before the view is released; the view itself
        // is still on screen if the user cleared data from inside the book.
        model.stop()
    }

    /// Books whose view is being replaced keep their web view alive until the
    /// screen that showed it has let go, so a view is never deallocated under a
    /// SwiftUI update.
    private var retiring: [BrowserModel] = []

    /// Puts a running view aside for the rebuild, and lets go of it on the next
    /// turn of the run loop, once the screen has moved on.
    private func setAside(_ model: BrowserModel) {
        retiring.append(model)
        DispatchQueue.main.async { [weak self] in
            _ = self?.retiring.removeAll { $0 === model }
        }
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

    private func addOrder(_ id: UUID) {
        order.removeAll { $0 == id }
        order.append(id)
    }
}
