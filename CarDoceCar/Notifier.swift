import Foundation
import UIKit
import UserNotifications
import BackgroundTasks
import FirebaseAuth
import FirebaseFirestore

/// Notificações do iPhone sem conta paga da Apple: tudo é gerado no próprio aparelho.
/// - Mudanças na agenda (novo, remarcado, excluído, cliente confirmou, pediu para reagendar, quer agendar):
///   na hora com o app aberto; com o app fechado, quando o iOS deixa o app atualizar em segundo plano.
/// - Lembrete antes de cada serviço e resumo do dia: agendados no aparelho, chegam na hora certa mesmo com o app fechado.
@MainActor
final class Notifier: NSObject, ObservableObject {
    static let shared = Notifier()
    nonisolated static let refreshTaskId = "br.com.cardocecar.app.refresh"

    enum Permission { case unknown, allowed, denied }
    @Published var permission: Permission = .unknown

    // Preferências (guardadas no aparelho).
    @Published var changesOn: Bool { didSet { defaults.set(changesOn, forKey: "n.changes") } }
    @Published var remindersOn: Bool { didSet { defaults.set(remindersOn, forKey: "n.reminders"); rescheduleLast() } }
    @Published var leadMinutes: Int { didSet { defaults.set(leadMinutes, forKey: "n.lead"); rescheduleLast() } }
    @Published var dailyOn: Bool { didSet { defaults.set(dailyOn, forKey: "n.daily"); rescheduleLast() } }

    private let defaults = UserDefaults.standard
    private let center = UNUserNotificationCenter.current()
    /// Situação conhecida de cada agendamento ("horário|resposta|pós-venda|excluído"), por usuário.
    private var known: [String: String] = [:]
    private var knownUid = ""
    /// Logo depois da primeira carga, só registra o que existe (sem avisar).
    private var quietUntil = Date.distantPast
    private var lastAppointments: [Appointment] = []
    /// Agendamentos alterados NESTE iPhone há pouco: não avisa o próprio aparelho.
    /// (Mudanças feitas no site ou em outro aparelho, mesmo com o mesmo login, avisam.)
    private var localChanges: [String: Date] = [:]

    func markLocal(_ id: String) {
        localChanges[id] = Date()
    }

    private func isLocal(_ id: String) -> Bool {
        guard let at = localChanges[id] else { return false }
        return Date().timeIntervalSince(at) < 120
    }

    private override init() {
        let d = UserDefaults.standard
        changesOn = d.object(forKey: "n.changes") as? Bool ?? true
        remindersOn = d.object(forKey: "n.reminders") as? Bool ?? true
        leadMinutes = d.object(forKey: "n.lead") as? Int ?? 30
        dailyOn = d.object(forKey: "n.daily") as? Bool ?? true
        super.init()
    }

    // MARK: Permissão

    func setUp() {
        center.delegate = self
        Task { await refreshPermission() }
    }

    func refreshPermission() async {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: permission = .allowed
        case .denied: permission = .denied
        default: permission = .unknown
        }
    }

    /// Pede a permissão uma vez (na primeira abertura da agenda).
    func requestIfNeeded() async {
        await refreshPermission()
        guard permission == .unknown else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        await refreshPermission()
        rescheduleLast()
    }

    func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    // MARK: Sessão

    /// Guarda quem está logado e a unidade (para a atualização em segundo plano).
    func start(uid: String, unitId: String) {
        defaults.set(uid, forKey: "n.uid")
        defaults.set(unitId, forKey: "n.unit")
        loadKnown(uid: uid)
        Self.scheduleBackgroundRefresh()
    }

    func stop() {
        defaults.removeObject(forKey: "n.uid")
        defaults.removeObject(forKey: "n.unit")
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        lastAppointments = []
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskId)
    }

    private func loadKnown(uid: String) {
        guard knownUid != uid else { return }
        knownUid = uid
        if let saved = defaults.dictionary(forKey: "n.known.\(uid)") as? [String: String] {
            known = saved
        } else {
            known = [:]
            quietUntil = Date().addingTimeInterval(10)
        }
    }

    private func saveKnown() {
        // Não deixa crescer para sempre: some o que é de mais de 120 dias atrás.
        let cutoff = isoDay(Calendar.current.date(byAdding: .day, value: -120, to: Date()) ?? Date())
        known = known.filter { String($0.value.prefix(10)) >= cutoff }
        defaults.set(known, forKey: "n.known.\(knownUid)")
    }

    // MARK: Mudanças na agenda

    private func signature(_ a: Appointment) -> String {
        let w = a.whatsApp
        return "\(a.slotKey)|\(w.confirmation)@\(w.confirmationFor)|\(w.postSaleReply)\(w.postSaleResolved ? "!" : "")|\(a.isDeleted ? 1 : 0)"
    }

    /// Compara com o que já era conhecido e avisa o que outras pessoas (ou clientes) mudaram.
    func process(_ items: [Appointment], uid: String) {
        guard !uid.isEmpty else { return }
        loadKnown(uid: uid)
        let quiet = Date() < quietUntil || !changesOn
        let today = isoDay(Date())
        for a in items {
            let sig = signature(a)
            let old = known[a.id]
            known[a.id] = sig
            guard !quiet, old != sig else { continue }
            if let note = describeChange(a, old: old, uid: uid, today: today) {
                post(id: "chg-\(a.id)-\(sig.hashValue)", title: note.title, body: note.body)
            }
        }
        saveKnown()
    }

    private func describeChange(_ a: Appointment, old: String?, uid: String, today: String) -> (title: String, body: String)? {
        let name = a.client.isEmpty ? "Cliente" : a.client
        let when = slotText(a)
        let what = [a.car, a.service].filter { !$0.isEmpty }.joined(separator: " · ")
        let w = a.whatsApp

        guard let old else {
            // Agendamento que o aparelho ainda não conhecia.
            if a.isDeleted { return nil }
            if w.postSaleReply == "book" && !w.postSaleResolved {
                return ("🗓️ \(name) quer agendar", "Respondeu o pós-venda pelo WhatsApp. \(what)".trimmed)
            }
            guard !isLocal(a.id), a.date >= today else { return nil }
            let by = a.createdByName.isEmpty ? "" : " · por \(a.createdByName)"
            return ("Novo agendamento", "\(name) · \(when)\(what.isEmpty ? "" : "\n\(what)")\(by)")
        }

        let parts = old.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4 else { return nil }
        let (oldSlot, oldAnswer, oldPost, oldDeleted) = (parts[0], parts[1], parts[2], parts[3])

        if a.isDeleted {
            guard oldDeleted == "0", !isLocal(a.id) else { return nil }
            let by = a.deletedByName.isEmpty ? "" : " · por \(a.deletedByName)"
            return ("Agendamento excluído", "\(name) · \(when)\(by)")
        }
        if oldDeleted == "1" {
            guard !isLocal(a.id) else { return nil }
            return ("Agendamento restaurado", "\(name) · \(when)")
        }
        let answer = "\(w.confirmation)@\(w.confirmationFor)"
        if answer != oldAnswer && w.confirmationFor == a.slotKey {
            if w.confirmation == "confirmed" { return ("✅ \(name) confirmou", "Vem \(when). Respondeu pelo WhatsApp.") }
            if w.confirmation == "reschedule" { return ("📅 \(name) pediu para reagendar", "Era \(when). Combine um novo horário.") }
        }
        if oldSlot != a.slotKey && !isLocal(a.id) && !a.isCompleted {
            let by = a.updatedByName.isEmpty ? "" : " · por \(a.updatedByName)"
            return ("Agendamento remarcado", "\(name) · agora \(when)\(by)")
        }
        let post = "\(w.postSaleReply)\(w.postSaleResolved ? "!" : "")"
        if post != oldPost && w.postSaleReply == "book" && !w.postSaleResolved {
            return ("🗓️ \(name) quer agendar", "Respondeu o pós-venda pelo WhatsApp. \(what)".trimmed)
        }
        return nil
    }

    private func slotText(_ a: Appointment) -> String {
        let today = isoDay(Date())
        let tomorrow = isoDay(Date().addingTimeInterval(86_400))
        let day = a.date == today ? "hoje" : a.date == tomorrow ? "amanhã" : formatDay(a.date, "EEE, dd/MM")
        return a.time.isEmpty ? day : "\(day) às \(a.time)"
    }

    private func post(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = "agenda"
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    func sendTest() {
        post(id: "teste-\(Date().timeIntervalSince1970)", title: "Car Doce Car", body: "As notificações estão funcionando neste iPhone. ✅")
    }

    // MARK: Lembretes agendados no aparelho

    private func rescheduleLast() { scheduleLocal(lastAppointments) }

    /// Lembrete antes de cada serviço em aberto + resumo do dia às 7h30 (o iOS guarda até 64).
    func scheduleLocal(_ appointments: [Appointment]) {
        lastAppointments = appointments
        let now = Date()
        let today = isoDay(now)
        let open = appointments.filter { !$0.isDeleted && !$0.isCompleted && $0.date >= today }
        var requests: [UNNotificationRequest] = []

        if dailyOn {
            let byDay = Dictionary(grouping: open, by: \.date)
            for date in byDay.keys.sorted().prefix(7) {
                guard let day = parseISO(date),
                      let fire = Calendar.current.date(bySettingHour: 7, minute: 30, second: 0, of: day), fire > now else { continue }
                let list = (byDay[date] ?? []).sorted { $0.time < $1.time }
                let content = UNMutableNotificationContent()
                content.title = list.count == 1 ? "Hoje: 1 serviço agendado" : "Hoje: \(list.count) serviços agendados"
                content.body = list.prefix(4).map { "\($0.time.isEmpty ? "--:--" : $0.time) · \($0.client.isEmpty ? "Cliente" : $0.client)" }
                    .joined(separator: "\n") + (list.count > 4 ? "\ne mais \(list.count - 4)" : "")
                content.sound = .default
                content.threadIdentifier = "resumo"
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                requests.append(UNNotificationRequest(identifier: "day-\(date)", content: content,
                                                      trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
            }
        }

        if remindersOn {
            let upcoming = open.compactMap { a -> (Appointment, Date)? in
                guard let day = parseISO(a.date), let m = timeToMinutes(a.time),
                      let start = Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: day) else { return nil }
                let fire = start.addingTimeInterval(-Double(leadMinutes) * 60)
                return fire > now ? (a, fire) : nil
            }
            .sorted { $0.1 < $1.1 }
            .prefix(55)
            for (a, fire) in upcoming {
                let content = UNMutableNotificationContent()
                content.title = "Daqui a \(leadText(leadMinutes)): \(a.client.isEmpty ? "cliente" : a.client)"
                var lines = ["Às \(a.time)" + (a.car.isEmpty ? "" : " · \(a.car)")]
                if !a.service.isEmpty { lines.append(a.service) }
                if isClientConfirmed(a) { lines.append("Cliente confirmou pelo WhatsApp ✅") }
                content.body = lines.joined(separator: "\n")
                content.sound = .default
                content.threadIdentifier = "lembretes"
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                requests.append(UNNotificationRequest(identifier: "rem-\(a.id)", content: content,
                                                      trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
            }
        }

        let center = self.center
        center.getPendingNotificationRequests { pending in
            let old = pending.map(\.identifier).filter { $0.hasPrefix("rem-") || $0.hasPrefix("day-") }
            center.removePendingNotificationRequests(withIdentifiers: old)
            for request in requests { center.add(request) }
        }
    }

    // MARK: Segundo plano

    static func registerBackgroundTask() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshTaskId, using: nil) { task in
            guard let task = task as? BGAppRefreshTask else { task.setTaskCompleted(success: false); return }
            scheduleBackgroundRefresh()
            let work = Task { @MainActor in
                await Notifier.shared.backgroundCheck()
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    /// Pede ao iOS para acordar o app de tempos em tempos (no mínimo a cada 15 min; o iOS decide quando).
    nonisolated static func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskId)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Busca a agenda no servidor e avisa o que mudou desde a última vez.
    func backgroundCheck() async {
        guard let uid = defaults.string(forKey: "n.uid"), let unitId = defaults.string(forKey: "n.unit"),
              Auth.auth().currentUser?.uid == uid else { return }
        let db = Firestore.firestore()
        let sameUnit = db.collection("appointments").whereField("unitId", isEqualTo: unitId)
        let from = isoDay(Date().addingTimeInterval(-86_400))
        do {
            let recent = try await sameUnit.whereField("date", isGreaterThanOrEqualTo: from).getDocuments(source: .server)
            let bookings = try await sameUnit.whereField("postSaleReply", isEqualTo: "book").getDocuments(source: .server)
            let docs = recent.documents + bookings.documents
            let items = docs.map { Appointment(id: $0.documentID, data: $0.data()) }
            process(items, uid: uid)
            scheduleLocal(items)
        } catch {
            // Sem internet: tenta na próxima.
        }
    }
}

func leadText(_ minutes: Int) -> String {
    minutes < 60 ? "\(minutes) min" : minutes == 60 ? "1 hora" : "\(minutes / 60) horas"
}

extension Notifier: UNUserNotificationCenterDelegate {
    /// Mostra o aviso mesmo com o app aberto.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        completionHandler()
    }
}
