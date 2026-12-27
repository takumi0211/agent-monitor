import Combine
import Foundation

@MainActor final class Monitor: ObservableObject {
    @Published var work = WorkHistory()
    @Published var costMode = false
    var savedRows = [String: WorkRow]()
    var lastArchive = Date.distantPast
    let accountingQueue = DispatchQueue(label: "Agent.accounting", qos: .utility)
    @Published var rows = [Session]()
    @Published private(set) var activity = ActivityWindow.Lanes()
    private(set) var routingRows = [Session]()
    private(set) var contextRows = [Session]()
    var treeRows: [Session] { rows + contextRows }
    @Published var agyUnavailable = false
    @Published var refreshed: Date?
    let launched = Date()
    var attempts = [String: Date]()
    var lunaRetry = Luna.Retry()
    @Published var summarizing = false
    @Published var summaryFailed = false
    private let settings: UserDefaults
    @Published var enabled: Bool {
        didSet { settings.set(enabled, forKey: "lunaOn") }
    }
    @Published var includeAll: Bool {
        didSet { settings.set(includeAll, forKey: "lunaIncludeAll") }
    }
    @Published var briefs: [String: Brief]
    @Published var names: [String: String]
    @Published var goals: [String: String]

    init(settings: UserDefaults = .standard) {
        self.settings = settings
        includeAll = settings.bool(forKey: "lunaIncludeAll")
        enabled = settings.bool(forKey: "lunaOn")
        names = settings.dictionary(forKey: "sessionNames") as? [String: String] ?? [:]
        goals = settings.dictionary(forKey: "sessionGoals") as? [String: String] ?? [:]
        let cache = settings.data(forKey: "lunaCache") ?? Data()
        briefs = (try? JSONDecoder().decode([String: Brief].self, from: cache)) ?? [:]
    }

    func persistBriefs() {
        settings.set(try? JSONEncoder().encode(briefs), forKey: "lunaCache")
    }

    func name(_ row: Session) -> String {
        if let title = row.sourceTitle { return title }
        if let custom = names[row.uid] { return custom }
        if let title = validBrief(row)?.name, !title.isEmpty { return title }
        return row.title
    }
    func caption(_ row: Session) -> String {
        if let activity = validBrief(row)?.activity, !activity.isEmpty { return activity }
        return goal(row)
    }
    func goal(_ row: Session) -> String { goals[row.uid] ?? row.goal ?? validBrief(row)?.goal ?? "" }
    func setGoal(_ row: Session, _ text: String) {
        let value = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(140))
        goals[row.uid] = value.isEmpty ? nil : value
        settings.set(goals, forKey: "sessionGoals")
    }
    func rename(_ row: Session, to value: String) {
        let title = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(90))
        names[row.uid] = title.isEmpty ? nil : title
        settings.set(names, forKey: "sessionNames")
    }
    @Published var unavailable: Session?
    @Published var scanning = false
    let dismissed = PassthroughSubject<Void, Never>()
    var changed: () -> Void = {}
    var running: Int { rows.filter { $0.phase == .running }.count }
    var waiting: Int { rows.filter(\.attention).count }
    func apply(_ snapshot: SessionSnapshot) {
        let tasks = snapshot.visibleTasks
        LauncherCache(settings).update(snapshot)
        let lanes = ActivityWindow.lanes(snapshot.rows, previous: activity, endingAt: snapshot.date)
        routingRows = snapshot.rows
        // Retain expired ancestors solely as connectors, never as active tasks.
        let records = Dictionary(uniqueKeysWithValues: routingRows.map { ($0.uid, $0) })
        var seen = Set(tasks.map(\.uid))
        contextRows = []
        for task in tasks {
            var next = task.parent
            while let id = next, seen.insert(id).inserted, let ancestor = records[id] {
                contextRows.append(ancestor)
                next = ancestor.parent
            }
        }
        if rows != tasks { rows = tasks }
        if activity != lanes { activity = lanes }
        agyUnavailable = snapshot.agyUnavailable
        refreshed = snapshot.date
    }

    func scan() {
        guard !scanning else { return }
        scanning = true
        let saved = settings.dictionary(forKey: "delegatedSessions") as? [String: String] ?? [:]
        let launchers = LauncherCache(settings).links(at: Date())
        let excerpts = enabled && includeAll
        DispatchQueue.global(qos: .utility).async {
            let snapshot = SessionSnapshot.read(at: Date(), links: saved, excerpts: excerpts, launchers: launchers)
            DispatchQueue.main.async {
                self.apply(snapshot)
                self.archive(snapshot)
                self.scanning = false
                self.changed()
                self.summarizeIfNeeded()
            }
        }
    }
}
