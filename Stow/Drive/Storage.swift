import Foundation

struct Storage {
    let used: Int64?
    let locked: Set<Int64>
    let available: Int64?

    init(_ items: [Entry], maximum: Int64?) {
        // Each bound subtree consumes space exactly once. Children inside personal folders
        // are independent saves, sorted alongside root-level saves.
        var index: [Int64:Entry] = [:]
        for item in items { if let node = item.node { index[node] = item } }
        var roots = [Int64:Int64]()
        var invalid = false
        for item in items {
            guard let node = item.node, !item.personal else { continue }
            var top = node, parent = item.parent ?? 0, seen: Set<Int64> = [node]
            while parent != 0 {
                guard seen.insert(parent).inserted, let ancestor = index[parent] else { invalid = true; break }
                if !ancestor.personal { top = parent }
                parent = ancestor.parent ?? 0
            }
            roots[node] = top
        }
        let units = Set(roots.values).compactMap { index[$0] }.sorted {
            let lhs = $0.date ?? .distantPast, rhs = $1.date ?? .distantPast
            return lhs == rhs ? ($0.node ?? 0) < ($1.node ?? 0) : lhs < rhs
        }
        used = invalid ? nil : (try? sumBytes(units.map(\.size)))
        guard let maximum, let used else {
            available = nil
            locked = Set(roots.keys)
            return
        }
        available = max(0,maximum-used)
        var left = maximum, over = false, blocked = Set<Int64>()
        for item in units {
            guard let size = item.size, let node = item.node else { continue }
            if over || size > left { blocked.insert(node); over = true }
            else { left -= size }
        }
        locked = Set(roots.compactMap { blocked.contains($0.value) ? $0.key : nil })
    }
}
struct Quote {
    var items: [Entry]
    var target: Int64
    var total: Int64
    var sizes: [String:Int64]
    var available: Int64
    var fits: Bool { total <= available }
}

extension Desk {
    var storage: Storage { Storage(inventory,maximum:verified ? capacity : nil) }
    func invalidateInventory() {
        verified = false
        revisionOfLoad += 1
        inventoryTask?.cancel()
        inventoryTask = nil
    }
    func reloadInventory() async throws {
        guard online else { throw Issue.access }
        if inventoryTask == nil {
            revisionOfLoad += 1
            inventoryTask = Task { try await self.fetchInventory() }
        }
        let load = revisionOfLoad
        defer { if revisionOfLoad == load { inventoryTask = nil } }
        guard let inventoryTask else { throw CancellationError() }
        let entries = try await inventoryTask.value
        try api.check()
        guard load == revisionOfLoad else { throw CancellationError() }
        inventory = entries
        verified = true
    }
    private func fetchInventory() async throws -> [Entry] {
        var all = try await api.tree()
        let missing = all.filter { !$0.folder && (($0.video && $0.cover == nil) || $0.size == nil) }.compactMap(\.lookup)
        if let extras = try? await api.metadata(missing) {
            for i in all.indices {
                guard let key = all[i].lookup, let other = extras[key], !other.folder, !all[i].folder else { continue }
                if all[i].video && all[i].cover == nil { all[i].cover = other.cover }
                if all[i].size == nil, all[i].source == key { all[i].size = other.size }
            }
        }
        try api.check()
        return all
    }
    func resolve(_ entry: Entry) -> Entry {
        guard let node = entry.node, let newer = inventory.first(where: { $0.node == node }) else { return entry }
        var copy = newer
        copy.cover = newer.cover ?? entry.cover
        copy.stream = newer.stream ?? entry.stream
        copy.file = newer.file ?? entry.file
        return copy
    }
    func checkTarget(_ id: Int64) throws {
        guard id == 0 || inventory.contains(where: { $0.node == id && $0.personal && $0.folder }) else {
            throw Issue("Choose an existing folder in My drive.")
        }
    }
    func granted(_ item: Entry) throws -> Entry {
        guard item.local == nil else { return item }
        guard verified, storage.available != nil else { throw Issue("Refresh your account to check access.") }
        let candidates = inventory.filter {
            guard !item.folder, !$0.folder else { return false }
            if let id = item.node { return $0.node == id }
            guard let key = item.virtual ?? item.source else { return false }
            return $0.source == key || $0.virtual == key
        }
        guard !candidates.isEmpty else { throw Issue("Save this file to My drive first.") }
        let locks = storage.locked
        guard let match = candidates.first(where: { !locks.contains($0.node ?? -1) }) else { throw Issue.locked }
        return match
    }
    func media(_ item: Entry) async throws -> Entry {
        if item.local != nil { return item }
        try api.check()
        var saved = try granted(item)
        if saved.file == nil || (saved.video && saved.stream == nil), let source = saved.source {
            var extra = try? await api.detail(source)
            if extra == nil { extra = try? await api.metadata([source])[source] }
            if let extra, !extra.folder, extra.aliases.contains(source) {
                saved.file = saved.file ?? extra.file
                saved.stream = saved.stream ?? extra.stream
            }
        }
        try api.check()
        _ = try granted(saved)
        guard saved.stream != nil || saved.file != nil else { throw Issue("A preview is unavailable for this file.") }
        return saved
    }
    func change(_ action: String, item: Entry? = nil, title: String = "", parent: Int64 = 0) async throws {
        guard !busyWrite else { throw Issue("Another drive update is in progress.") }
        busyWrite = true
        defer { busyWrite = false }
        if action == "delete", let item, item.local != nil {
            try FileManager.default.removeItem(at:localURL(item))
            reloadDevice()
            record.recents.removeAll { $0 == item.id }
            record.proof[item.id] = nil
            return
        }
        guard online else { throw Issue.access }
        let name = title.trimmingCharacters(in:.whitespacesAndNewlines)
        if action == "delete", let id = item?.node {
            let result = try await api.call("resource","DELETE",["id":String(id)])
            guard flag(result) != false else { throw Issue.invalid }
        } else {
            var body: Map = [:]
            if action == "move" || action == "folder" {
                try checkTarget(parent)
                guard parent != item?.node else { throw Issue.invalid }
                body["parentId"] = parent
            }
            if action != "move" {
                guard !name.isEmpty else { throw Issue("Enter a name.") }
                body["name"] = name
            }
            if let node = item?.node { body["id"] = node }
            guard let row = try await api.call("resource/"+action,"POST",body:body) as? Map,
                  let id = number(row["id"]), item == nil || item?.node == id else { throw Issue.invalid }
        }
        invalidateInventory()
        revision += 1
        try await reloadInventory()
    }

    func plan(_ choices: [Entry], target: Int64) async throws -> Quote {
        guard !choices.isEmpty else { throw Issue("Select files to save.") }
        var sources = Set<String>(), unique = [Entry](), sizes = [String:Int64]()
        try await reloadInventory()
        try checkTarget(target)
        for choice in choices {
            guard let code = choice.virtual else { throw Issue("This item has no save link. Refresh the share.") }
            guard sources.insert(code).inserted else { continue }
            unique.append(choice)
            guard let info = try await api.call("resource/bind/preview","POST",body:["externalLinks":code]) as? Map,
                  number(info["fileCount"]) != nil, let required = number(info["selectedBytes"]) else { throw Issue.invalid }
            sizes[code] = required
        }
        guard let available = storage.available else { throw Issue("Refresh storage to check your available space.") }
        let needed: [Int64?] = unique.map { item in
            if inventory.contains(where: { $0.parent == target && $0.source == item.virtual && $0.folder == item.folder }) { return 0 }
            return sizes[item.virtual ?? ""]
        }
        return Quote(items:unique,target:target,total:try sumBytes(needed),sizes:sizes,available:available)
    }

    func commit(_ quote: Quote, saved: @MainActor (Entry) -> Void) async throws {
        guard !busyWrite else { throw Issue("Another transfer is writing to My drive.") }
        busyWrite = true
        defer { busyWrite = false }
        let target = quote.target
        var remaining = quote.items
        let tracking = String(target)
        while !remaining.isEmpty {
            try await reloadInventory()
            try checkTarget(target)
            var todo: [Entry] = []
            for item in remaining {
                if let copy = inventory.first(where: { $0.parent == target && $0.source == item.virtual && $0.folder == item.folder }) {
                    mark(copy)
                    saved(item)
                    record.pendingSaves[tracking]?.removeAll { $0 == item.virtual }
                } else { todo.append(item) }
            }
            if todo.isEmpty { break }
            guard let available = storage.available,
                  try sumBytes(todo.map { quote.sizes[$0.virtual ?? ""] }) <= available else { throw Issue.space }
            let chunk = Array(todo.prefix(100)), links = chunk.compactMap(\.virtual)
            guard links.count == chunk.count else { throw Issue.invalid }
            record.pendingSaves[tracking] = Array(Set((record.pendingSaves[tracking] ?? []) + links))
            do {
                let body: Map = ["externalLinks":links,"parentId":target]
                guard let data = try await api.call("resource/bind/batch","POST",body:body) as? [Map], data.count == chunk.count else { throw Issue.invalid }
                let copies = try data.map { try Entry.read($0,cloud:true) }
                guard Set(copies.map(\.id)).count == chunk.count else { throw Issue.invalid }
                for item in chunk {
                    guard let key = item.virtual, let copy = copies.first(where: {
                        $0.source == key && $0.parent == target && $0.folder == item.folder
                    }), let size = copy.size, size == quote.sizes[key] else { throw Issue.invalid }
                }
                for item in chunk {
                    if let copy = copies.first(where: { $0.source == item.virtual }) { mark(copy) }
                    saved(item)
                    record.pendingSaves[tracking]?.removeAll { $0 == item.virtual }
                }
            } catch {
                invalidateInventory()
                try await reloadInventory()
                for item in chunk where inventory.contains(where: { $0.parent == target && $0.source == item.virtual && $0.folder == item.folder }) {
                    saved(item)
                    record.pendingSaves[tracking]?.removeAll { $0 == item.virtual }
                }
                revision += 1
                throw Issue("Only confirmed files were cleared. Recheck the remaining selection before retrying.")
            }
            invalidateInventory()
            revision += 1
            remaining = Array(todo.dropFirst(chunk.count))
        }
        try await reloadInventory()
        message("Saved to My drive")
        ads.queueInterstitial()
    }
}
