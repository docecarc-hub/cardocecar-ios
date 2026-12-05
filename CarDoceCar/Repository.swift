import Foundation
import FirebaseAuth
import FirebaseFirestore

/// Acesso ao Firebase. Mesmo projeto, mesmas coleções e mesmas regras do site e do Android.
enum Repository {
    static var db: Firestore { Firestore.firestore() }
    static var appointments: CollectionReference { db.collection("appointments") }

    /// Worker da Cloudflare que envia os avisos (o mesmo do site e do Android).
    static let notifyURL = "https://sitecar-notificacoes.sitecar-notificacoes-cardocecar.workers.dev/"

    // MARK: Gravações

    /// Quem mexeu por último e quando (as regras do Firestore conferem esses campos).
    static func audit(_ actor: Profile) -> [String: Any] {
        ["updatedBy": actor.uid, "updatedByName": actor.name, "updatedAt": FieldValue.serverTimestamp()]
    }

    static func withAudit(_ fields: [String: Any], _ actor: Profile) -> [String: Any] {
        fields.merging(audit(actor)) { _, new in new }
    }

    static func setCompleted(_ id: String, _ completed: Bool, actor: Profile) async throws {
        var fields: [String: Any] = ["isCompleted": completed]
        fields["completedAt"] = completed ? FieldValue.serverTimestamp() : NSNull()
        try await appointments.document(id).updateData(withAudit(fields, actor))
    }

    static func setStarred(_ id: String, _ starred: Bool, actor: Profile) async throws {
        try await appointments.document(id).updateData(withAudit(["isStarred": starred], actor))
    }

    /// Novo agendamento na unidade. Depois avisa a equipe (sem travar se o aviso falhar).
    static func create(unitId: String, fields: [String: Any], actor: Profile) async throws {
        var data = fields
        data["unitId"] = unitId
        data["isStarred"] = false
        data["isCompleted"] = false
        data["createdBy"] = actor.uid
        data["createdByName"] = actor.name
        data["createdAt"] = FieldValue.serverTimestamp()
        let ref = appointments.document()
        await Notifier.shared.markLocal(ref.documentID)
        try await ref.setData(data)
        await notify(ref.documentID, event: "created")
    }

    /// Altera campos, registrando quem alterou. Remarcou (data/horário) → avisa a equipe.
    static func update(_ id: String, fields: [String: Any], actor: Profile, rescheduled: Bool) async throws {
        await Notifier.shared.markLocal(id)
        try await appointments.document(id).updateData(withAudit(fields, actor))
        if rescheduled { await notify(id, event: "rescheduled") }
    }

    static func moveToTrash(_ id: String, actor: Profile) async throws {
        await Notifier.shared.markLocal(id)
        let fields: [String: Any] = [
            "isDeleted": true, "deletedAt": FieldValue.serverTimestamp(),
            "deletedBy": actor.uid, "deletedByName": actor.name,
        ]
        try await appointments.document(id).updateData(withAudit(fields, actor))
    }

    static func restore(_ id: String, actor: Profile) async throws {
        await Notifier.shared.markLocal(id)
        let fields: [String: Any] = ["isDeleted": false, "deletedAt": NSNull(), "deletedBy": NSNull(), "deletedByName": NSNull()]
        try await appointments.document(id).updateData(withAudit(fields, actor))
    }

    static func removeForever(_ id: String) async throws {
        try await appointments.document(id).delete()
    }

    /// "Preciso reagendar" resolvido sem mudar o horário (cliente manteve ou desistiu).
    static func resolveReschedule(_ a: Appointment, actor: Profile) async throws {
        try await appointments.document(a.id).updateData(withAudit(["rescheduleResolvedFor": a.slotKey], actor))
    }

    /// "Quero agendar" do pós-venda resolvido.
    static func resolveBooking(_ id: String, actor: Profile) async throws {
        try await appointments.document(id).updateData(withAudit(["postSaleResolved": true], actor))
    }

    static func markWinbackCalled(unitId: String, key: String, actor: Profile) async throws {
        try await db.collection("winbackCalls").document("\(unitId)_\(key)").setData([
            "unitId": unitId, "key": key, "calledBy": actor.uid, "calledByName": actor.name,
            "calledAt": FieldValue.serverTimestamp(),
        ])
    }

    /// Busca (uma vez) os agendamentos da unidade entre duas datas, sem os da lixeira.
    static func fetchBetween(unitId: String, start: String, end: String) async throws -> [Appointment] {
        let snapshot = try await appointments
            .whereField("unitId", isEqualTo: unitId)
            .whereField("date", isGreaterThanOrEqualTo: start)
            .whereField("date", isLessThanOrEqualTo: end)
            .getDocuments()
        return snapshot.documents.map { Appointment(id: $0.documentID, data: $0.data()) }.filter { !$0.isDeleted }
    }

    // MARK: Worker

    private static func post(_ path: String, body: [String: Any]) async -> (Int, [String: Any]) {
        guard let user = Auth.auth().currentUser, let token = try? await user.getIDToken(),
              let url = URL(string: notifyURL + path) else { return (0, ["error": "Faça login de novo."]) }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, json)
        } catch {
            return (0, ["error": "Sem conexão. Tente de novo."])
        }
    }

    /// Pede ao Worker para avisar a unidade ("created", "rescheduled", "cancelled", "restored"). Nunca falha.
    static func notify(_ appointmentId: String, event: String) async {
        _ = await post("", body: ["appointmentId": appointmentId, "event": event])
    }

    /// Envia agora o lembrete oficial do WhatsApp. Devolve nil ou a mensagem de erro.
    static func sendClientReminder(_ appointmentId: String) async -> String? {
        let (status, json) = await post("whatsapp/remind", body: ["appointmentId": appointmentId])
        if (200..<300).contains(status) { return nil }
        return (json["error"] as? String) ?? "Erro \(status)"
    }
}
