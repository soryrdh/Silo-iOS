import Foundation
import UIKit
import WebKit

/// Keeps each open page alive after its screen closes, so coming back lands on
/// the page it was left on, with its history and scroll position, instead of
/// starting over at the home page. A Cellu that is minimized is frozen and its
/// internet is cut (`freeze`), and it runs again only when it is opened
/// (`thaw`, build #86).
///
/// One web view per tab, keyed by the tab's own identifier: the tabs of a Cellu
/// are separate pages, but they are all built from that Cellu's store, phone and
/// proxy, so every tab carries the Cellu's whole identity.
///
/// A session is only thrown away when the Cellu's data is cleared, the Cellu is
/// deleted or its settings change, because each of those needs a fresh web view.
/// Releasing one never loses the page: `SiloStore` remembers it.
final class BrowserSessions {
    /// Live web views kept in memory. Older ones are released when the cap is
    /// reached or the phone is short of memory; reopening one resumes at the
    /// page it was on. Five tabs of one Cellu fill most of it on purpose: a tab
    /// that is released comes back at its page, but not at its scroll.
    static let capacity = 16

    private var models: [UUID: BrowserModel] = [:]
    /// Which Cellu each tab belongs to, so a Cellu's own changes reach all of
    /// its tabs and never another Cellu's.
    private var owners: [UUID: UUID] = [:]
    /// Oldest first, so the front of the list is the one to release.
    private var order: [UUID] = []
    private var memoryWarning: NSObjectProtocol?

    weak var store: SiloStore?

    init() {
        memoryWarning = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil, queue: .main) { [weak self] _ in
                self?.trim(keeping: 1, force: true)
            }
    }

    deinit {
        if let memoryWarning {
            NotificationCenter.default.removeObserver(memoryWarning)
        }
    }

    /// True when this tab already has a live web view that can be shown again
    /// without loading anything (build #123). Minimize keeps it; coming back
    /// uses it, so the page continues where it was instead of reloading.
    func hasModel(for key: UUID) -> Bool { models[key] != nil }

    /// The live web view for one tab of a Cellu, made on first use. A `startURL`
    /// opens that link in the running session rather than replacing it.
    func model(for silo: Silo, tab key: UUID, startURL: String?) -> BrowserModel {
        if let existing = models[key] {
            addOrder(key)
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
                    forget(key)
                    store?.pinStore(silo.storageID, for: silo.id)
                } else {
                    addOrder(key)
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
        models[key] = model
        owners[key] = id
        addOrder(key)
        store?.openBook(id)
        trim()
        return model
    }

    /// Freezes every live page of one Cellu when it is minimized and cuts its
    /// internet (build #86): each page stops loading, suspends its media and
    /// leaves the window, and the store's proxy is swapped for one that goes
    /// nowhere. Nothing in this Cellu sends or receives anything until `thaw`.
    func freeze(_ id: UUID) {
        var blocked = Set<ObjectIdentifier>()
        for (key, model) in models where owners[key] == id {
            model.freeze()
            let dataStore = model.webView.configuration.websiteDataStore
            if blocked.insert(ObjectIdentifier(dataStore)).inserted {
                ProxyConfigurator.block(dataStore)
            }
        }
    }

    /// Opens a frozen Cellu again: the real proxy goes back on each store and
    /// each page is allowed to continue where it stopped. The screen then
    /// shows the same web view again, with its DOM, history and scroll.
    func thaw(_ id: UUID) {
        var restored = Set<ObjectIdentifier>()
        for (key, model) in models where owners[key] == id {
            guard model.isFrozen else { continue }
            let dataStore = model.webView.configuration.websiteDataStore
            if restored.insert(ObjectIdentifier(dataStore)).inserted {
                ProxyConfigurator.apply(store?.proxy(for: model.silo), to: dataStore)
            }
            model.thaw()
        }
    }

    /// Drops the session's hold on a tab whose view is being replaced, without
    /// marking the book closed on the shelf: the new view opens a moment later.
    private func forget(_ key: UUID) {
        models.removeValue(forKey: key)
        owners.removeValue(forKey: key)
        order.removeAll { $0 == key }
    }

    /// Ends every session of a book: all of its tabs go together, because they
    /// are all in the store being cleared or freed. The caller either clears the
    /// book's data or has already remembered where the page was.
    func discard(_ id: UUID) {
        let keys = models.compactMap { key, model in model.silo.id == id ? key : nil }
        for key in keys {
            guard let model = models.removeValue(forKey: key) else { continue }
            owners.removeValue(forKey: key)
            order.removeAll { $0 == key }
            store?.closeBook(id)
            // Stop the network work and blank the page before the view is
            // released; the view itself is still on screen if the user cleared
            // data from inside the book. A page left running kept its timers and
            // sockets, and its session, with nothing on screen (build #49).
            model.retire()
        }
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
    ///
    /// A frozen Cellu keeps its pages until a memory warning forces them out
    /// (build #124): trimming used to let go of the oldest frozen page once 16
    /// tabs existed, so opening that Cellu loaded its site again instead of
    /// continuing where it stopped.
    func trim(keeping count: Int = BrowserSessions.capacity, force: Bool = false) {
        while order.count > count {
            let victim = order.first { key in
                guard let model = models[key] else { return true }
                return force || !model.isFrozen
            }
            // Every remaining page belongs to a minimized Cellu: keep them.
            guard let key = victim else { break }
            guard let model = models[key] else {
                order.removeAll { $0 == key }
                continue
            }
            store?.rememberPage(model.currentURL, for: model.silo.id)
            let id = model.silo.id
            models.removeValue(forKey: key)
            owners.removeValue(forKey: key)
            order.removeAll { $0 == key }
            store?.closeBook(id)
            model.retire()
        }
    }

    private func addOrder(_ key: UUID) {
        order.removeAll { $0 == key }
        order.append(key)
    }
}
