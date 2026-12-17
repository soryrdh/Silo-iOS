import Foundation
import WebKit

/// A Cellu's page-side sign-in state, read out of its store and written back
/// into another.
///
/// Not every site keeps its sign-in in a cookie. Many put a token in
/// `localStorage` so a page does the signing in, and a few use session storage
/// or an IndexedDB record. Only the WebKit records that hold that — not the
/// caches, databases or service workers, which `CelluCacheArchive` and a fresh
/// load look after — are read here.
///
/// WebKit exposes these records for writing but has no API to read their
/// contents, so the page's own storage is asked instead: a script runs in its
/// origin, copies what it holds, and the app writes the values into a blank
/// page under the same origin in the Cellu the file is imported into. Nothing
/// crosses an origin: a host's values are read in that host's own page and
/// written back in that host's own page.
enum CelluSiteStorage {
    struct HostStorage: Codable, Equatable, Hashable {
        /// Origin the values belong to, e.g. `https://example.com`.
        var origin: String
        var local: [String: String]
        var session: [String: String]
        var indexedDB: [String: [Record]]

        /// The bytes this host's values come to once written as JSON, near
        /// enough to decide whether the host fits: the key and the value, plus
        /// a few for the quoting.
        var size: Int {
            var total = 0
            for (key, value) in local { total += key.utf8.count + value.utf8.count + 6 }
            for (key, value) in session { total += key.utf8.count + value.utf8.count + 6 }
            for records in indexedDB.values {
                for record in records {
                    total += record.key.utf8.count + record.value.utf8.count + 40
                }
            }
            return total
        }
    }

    /// A host an imported file may open: https only, and never a name or an
    /// address that resolves only on this phone's own network.
    static func isAllowedOrigin(_ origin: String) -> Bool {
        guard let url = URL(string: origin),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), !host.isEmpty else { return false }
        // A name that only resolves on a local network, with or without a dot
        // in front of it: `localhost` alone used to slip past a `.local` test.
        if host == "localhost" || host.hasSuffix(".localhost")
            || host.hasSuffix(".local") || host.hasSuffix(".internal") {
            return false
        }
        // Any IPv6 literal at all: the private ranges (`fc00::/7`, `fe80::/10`)
        // and the loopback address are not worth telling apart from a proxied
        // name, and a real site has a name.
        if host.contains(":") || host.hasPrefix("[") { return false }
        // A numeric host is written every way but plainly — `2130706433` is
        // 127.0.0.1, `0x7f.1` is the same address — so a number is refused
        // whole rather than parsed.
        // A plain dotted quad only: anything with a letter in a number
        // (`0x7f.1`) or a short form (`127.1`) is not a name a site uses, and
        // is refused by the all-digits test below.
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        // A single-label name (`router`, `nas`) is never a public site (build #85).
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty }) else { return false }
        let digitsOnly = parts.allSatisfy { part in !part.isEmpty && part.allSatisfy(\.isNumber) }
        guard digitsOnly else {
            // A host with a hex or single-number label is a numeric address
            // in disguise; a real name always has a letter in it.
            let hexish = parts.allSatisfy { part in
                !part.isEmpty && part.allSatisfy { $0.isNumber || $0 == "x" || ("a"..."f").contains($0) }
            }
            return !hexish
        }
        guard parts.count == 4 else { return false }
        let octets = parts.compactMap { UInt8($0) }
        guard octets.count == 4 else { return false }
        if octets[0] == 10 || octets[0] == 127 || octets[0] == 0 { return false }
        if octets[0] == 192, octets[1] == 168 { return false }
        if octets[0] == 169, octets[1] == 254 { return false }
        if octets[0] == 172, (16...31).contains(octets[1]) { return false }
        // The rest of the reserved space (build #85): carrier-grade NAT,
        // IETF protocol use, benchmarking, documentation and multicast.
        if octets[0] == 100, (64...127).contains(octets[1]) { return false }
        if octets[0] == 192, octets[1] == 0, octets[2] == 0 { return false }
        if octets[0] == 198, (18...19).contains(octets[1]) { return false }
        if octets[0] == 198, octets[1] == 51, octets[2] == 100 { return false }
        if octets[0] == 203, octets[1] == 0, octets[2] == 113 { return false }
        if octets[0] >= 224 { return false }
        return true
    }

    /// One value in one IndexedDB object store.
    struct Record: Codable, Equatable, Hashable {
        var database: String
        var store: String
        var key: String
        var value: String
    }

    struct Archive: Codable, Equatable, Hashable {
        var hosts: [HostStorage]
        /// Hosts with a cookie but no page storage. Theirs cannot be read
        /// (there is no page to run the script in without loading one), so the
        /// import opens each once to let the site sign in from its cookie.
        var openOnImport: [String]

        static let format = "cellu-site-storage-1"

        /// What one export may carry, so the file stays sign-in sized instead
        /// of sweeping up whatever a site keeps in its page: a few hundred
        /// kilobytes per site, four megabytes in all. An IndexedDB record over
        /// `recordLimit` is a blob (a file, a picture, a message body) rather
        /// than a sign-in, and is left out.
        static let archiveLimit = 4 * 1024 * 1024
        static let hostLimit = 256 * 1024
        static let recordLimit = 64 * 1024

        /// The same archive with every value over the limits left behind. A
        /// site too large to fit is dropped whole, and the file stops at the
        /// first one that would not fit, so a Cellu with hundreds of sites
        /// yields a file of the first few rather than of every site a little.
        func trimmed() -> Archive {
            var kept: [HostStorage] = []
            var total = 0
            for host in hosts {
                var one = host
                one.indexedDB = one.indexedDB.mapValues { records in
                    records.filter { $0.value.utf8.count <= Archive.recordLimit }
                }.filter { !$0.value.isEmpty }
                let size = one.size
                guard size <= Archive.hostLimit, total + size <= Archive.archiveLimit else { continue }
                total += size
                kept.append(one)
            }
            return Archive(hosts: kept, openOnImport: Array(openOnImport.prefix(Archive.maximumHosts)))
        }

        /// How many hosts one export visits. A Cellu with hundreds of cookies
        /// would otherwise load a page per host on every export.
        static let maximumHosts = 200

        var isEmpty: Bool { hosts.allSatisfy({ $0.local.isEmpty && $0.session.isEmpty && $0.indexedDB.isEmpty }) && openOnImport.isEmpty }
    }

    /// The readers and the writer run in the page's own context.
    static let readerScript = """
    (function () {
      function text(v) { try { return JSON.stringify(v); } catch (e) { return null; } }
      var local = {}, session = {};
      try { for (var i = 0; i < localStorage.length; i++) { var k = localStorage.key(i); local[k] = localStorage.getItem(k); } } catch (e) {}
      try { for (var i = 0; i < sessionStorage.length; i++) { var k = sessionStorage.key(i); session[k] = sessionStorage.getItem(k); } } catch (e) {}
      return text({ origin: location.origin, local: local, session: session });
    })();
    """

    static let writerScript = """
    (function (payload) {
      try { var data = JSON.parse(payload); } catch (e) { return '0'; }
      var written = 0;
      try {
        for (var k in data.local) { localStorage.setItem(k, data.local[k]); written++; }
        for (var k in data.session) { sessionStorage.setItem(k, data.session[k]); written++; }
      } catch (e) {}
      return String(written);
    })();
    """

    /// Splits a reader's answer into the host's own storage. `indexedDB` is
    /// filled by `readIndexedDB`, which needs a request the returned string
    /// cannot carry.
    static func parse(readerOutput output: Any?, fallbackOrigin: String) -> HostStorage? {
        let text: String
        if let value = output as? String {
            text = value
        } else if let value = output as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: value),
                  let json = String(data: data, encoding: .utf8) {
            text = json
        } else {
            return nil
        }
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        // The origin is the URL the app loaded, never the one the page names
        // (build #85): the reader runs in the page's own script world, so a
        // hostile page could claim another site and put its values there.
        let origin = fallbackOrigin
        let local = (object["local"] as? [String: Any])?
            .compactMapValues { $0 as? String } ?? [:]
        let session = (object["session"] as? [String: Any])?
            .compactMapValues { $0 as? String } ?? [:]
        guard !local.isEmpty || !session.isEmpty else { return nil }
        return HostStorage(origin: origin, local: local, session: session, indexedDB: [:])
    }

    /// The payload the writer script takes: only local and session storage,
    /// which a page can write; IndexedDB is written separately and left out so
    /// the script stays small enough to pass as one string.
    static func writerPayload(for host: HostStorage) -> String? {
        let object: [String: Any] = ["local": host.local, "session": host.session]
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// IndexedDB is read by a script that walks each database's object stores
    /// and returns every record it can serialise, so a nil or empty answer
    /// simply means the origin keeps nothing there.
    /// A promise the app awaits with `callAsyncJavaScript`: it resolves to the
    /// records as a JSON string, or `[]` when the origin keeps none.
    static let indexedDBReaderScript = """
    return new Promise(function (resolve) {
      function finish(json) { resolve(json); }
      if (!indexedDB || !indexedDB.databases) { finish('[]'); return; }
      indexedDB.databases().then(function (list) {
        var results = [], pending = list.length;
        if (!pending) { finish('[]'); return; }
        function done() { pending--; if (!pending) finish(JSON.stringify(results)); }
        list.forEach(function (info) {
          var req = indexedDB.open(info.name);
          req.onerror = done;
          req.onsuccess = function () {
            var db = req.result;
            var stores = Array.from(db.objectStoreNames), waiting = stores.length;
            if (!waiting) { db.close(); done(); return; }
            stores.forEach(function (name) {
              var all = db.transaction(name, 'readonly').objectStore(name).getAllKeys();
              all.onerror = function () { waiting--; if (!waiting) { db.close(); done(); } };
              all.onsuccess = function () {
                var keys = all.result || [];
                var gets = keys.map(function (key) {
                  return new Promise(function (settle) {
                    var one = db.transaction(name, 'readonly').objectStore(name).get(key);
                    one.onsuccess = function () { settle({ key: key, value: one.result }); };
                    one.onerror = function () { settle(null); };
                  });
                });
                Promise.all(gets).then(function (items) {
                  items.forEach(function (item) {
                    if (!item) { return; }
                    try {
                      results.push({ database: info.name, store: name,
                                     key: typeof item.key === 'string' ? item.key : JSON.stringify(item.key),
                                     value: JSON.stringify(item.value) });
                    } catch (e) {}
                  });
                  waiting--;
                  if (!waiting) { db.close(); done(); }
                });
              };
            });
          };
        });
      }, function () { finish('[]'); });
    });
    """

    /// Writes IndexedDB records into a page under `origin`. A database that
    /// does not exist is created; the record's value was JSON when it was read,
    /// so it goes back as the object it was.
    static let indexedDBWriterScript = """
    return new Promise(function (resolve) {
      var records = {records};
      if (!indexedDB || !records.length) { resolve('0'); return; }
      var groups = {}, written = 0, pending = 0;
      records.forEach(function (r) { (groups[r.database] = groups[r.database] || []).push(r); });
      var names = Object.keys(groups);
      pending = names.length;
      if (!pending) { resolve('0'); return; }
      function oneDone() { pending--; if (!pending) resolve(String(written)); }
      names.forEach(function (name) {
        var req = indexedDB.open(name);
        req.onerror = oneDone;
        req.onupgradeneeded = function () {
          var db = req.result;
          groups[name].forEach(function (r) {
            if (!db.objectStoreNames.contains(r.store)) db.createObjectStore(r.store);
          });
        };
        req.onsuccess = function () {
          var db = req.result;
          var items = groups[name], left = items.length;
          if (!left) { db.close(); oneDone(); return; }
          items.forEach(function (r) {
            try {
              var tx = db.transaction(r.store, 'readwrite');
              tx.oncomplete = function () { written++; left--; if (!left) { db.close(); oneDone(); } };
              tx.onerror = function () { left--; if (!left) { db.close(); oneDone(); } };
              tx.objectStore(r.store).put(JSON.parse(r.value), r.key);
            } catch (e) { left--; if (!left) { db.close(); oneDone(); } }
          });
        };
      });
    });
    """

    /// Values read from one host's page, as the export stores them.
    static func host(from readerOutput: Any?, indexedDBOutput: Any?, fallbackOrigin: String) -> HostStorage? {
        guard var host = parse(readerOutput: readerOutput, fallbackOrigin: fallbackOrigin) else { return nil }
        if let text = indexedDBOutput as? String,
           let data = text.data(using: .utf8),
           let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            host.indexedDB = Dictionary(grouping: items.compactMap { item -> Record? in
                guard let database = item["database"] as? String,
                      let store = item["store"] as? String,
                      let key = item["key"] as? String,
                      let value = item["value"] as? String else { return nil }
                return Record(database: database, store: store, key: key, value: value)
            }, by: \.database)
        }
        return host.local.isEmpty && host.session.isEmpty && host.indexedDB.isEmpty ? nil : host
    }

    /// JSON for the IndexedDB writer's `{records}` placeholder.
    static func recordsJSON(_ records: [Record]) -> String {
        let items = records.map { ["database": $0.database, "store": $0.store,
                                    "key": $0.key, "value": $0.value] }
        guard let data = try? JSONSerialization.data(withJSONObject: items),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }
}
