import Foundation

// Mesmas regras de src/utils/clientReminder.js e src/utils/winback.js do site.

/// "agora há pouco", "há 25 min", "há 3 h", "há 2 dias"
func describeAgo(_ date: Date?, now: Date = Date()) -> String {
    guard let date else { return "" }
    let minutes = max(0, now.timeIntervalSince(date) / 60)
    if minutes < 2 { return "agora há pouco" }
    if minutes < 60 { return "há \(Int(minutes.rounded())) min" }
    if minutes < 48 * 60 { return "há \(Int((minutes / 60).rounded())) h" }
    return "há \(Int((minutes / (24 * 60)).rounded())) dias"
}

/// O cliente tocou em "Preciso reagendar" e ninguém resolveu ainda (some ao remarcar).
func isPendingReschedule(_ a: Appointment) -> Bool {
    if a.isDeleted || a.isCompleted { return false }
    let w = a.whatsApp
    return w.confirmation == "reschedule" && w.confirmationFor == a.slotKey && w.rescheduleResolvedFor != a.slotKey
}

func isClientConfirmed(_ a: Appointment) -> Bool {
    a.whatsApp.confirmation == "confirmed" && a.whatsApp.confirmationFor == a.slotKey
}

func pendingReschedules(_ all: [Appointment]) -> [Appointment] {
    all.filter(isPendingReschedule).sorted { ($0.whatsApp.confirmationAt ?? .distantPast) < ($1.whatsApp.confirmationAt ?? .distantPast) }
}

/// "Quero agendar" do pós-venda ainda sem resposta (some quando o cliente ganha um horário).
func pendingBookings(_ requests: [Appointment], all: [Appointment], todayIso: String) -> [Appointment] {
    let booked = Set(all.filter { !$0.isDeleted && $0.date >= todayIso }.compactMap { phoneKey($0.phone) })
    return requests
        .filter { !$0.isDeleted && !$0.whatsApp.postSaleResolved && !booked.contains(phoneKey($0.phone) ?? "-") }
        .sorted { ($0.whatsApp.postSaleReplyAt ?? .distantPast) < ($1.whatsApp.postSaleReplyAt ?? .distantPast) }
}

enum WhatsTone { case info, ok, warn, fail }

let reminderSteps = ["Enviado", "Entregue", "Lido", "Respondeu"]

struct WhatsAppState {
    let tone: WhatsTone
    let title: String
    let detail: String
    /// Etapa alcançada (0 a 3); -1 = falhou.
    let step: Int
    var canReschedule = false
}

/// Situação do lembrete para a faixa do cartão (nil = sem lembrete para este horário).
func whatsAppState(_ a: Appointment, now: Date = Date()) -> WhatsAppState? {
    let w = a.whatsApp
    guard w.reminderFor == a.slotKey else { return nil }
    let answeredAgo = describeAgo(w.confirmationAt, now: now)
    if isClientConfirmed(a) {
        return WhatsAppState(tone: .ok, title: "Cliente confirmou presença", detail: "Respondeu pelo WhatsApp \(answeredAgo)".trimmed, step: 3)
    }
    if isPendingReschedule(a) {
        let detail = ["Pediu pelo WhatsApp \(answeredAgo)".trimmed, "combine o novo horário e remarque"].joined(separator: " · ")
        return WhatsAppState(tone: .warn, title: "Cliente pediu para reagendar", detail: detail, step: 3, canReschedule: true)
    }
    if w.confirmation == "reschedule" && w.confirmationFor == a.slotKey {
        return WhatsAppState(tone: .info, title: "Pedido de reagendamento resolvido", detail: "Mantido neste horário", step: 3)
    }
    if w.reminderStatus == "failed" {
        return WhatsAppState(tone: .fail, title: "Lembrete não entregue",
                             detail: w.reminderError.isEmpty ? "O WhatsApp recusou a mensagem" : w.reminderError, step: -1)
    }
    let step: Int
    switch w.reminderStatus {
    case "sending", "sent": step = 0
    case "delivered": step = 1
    case "read": step = 2
    default: return nil
    }
    let waiting = ["Aguardando entrega", "Aguardando o cliente ler", "Cliente leu, aguardando resposta"][step]
    let sentAgo = describeAgo(w.reminderSentAt, now: now)
    let detail = [sentAgo.isEmpty ? nil : "Enviado \(sentAgo)", waiting].compactMap { $0 }.joined(separator: " · ")
    return WhatsAppState(tone: .info, title: "Lembrete enviado pelo WhatsApp", detail: detail, step: step)
}

// MARK: - Clientes para chamar de volta

struct WinbackClient: Identifiable, Hashable {
    var id: String { key }
    let key: String
    let name: String
    let phone: String
    let car: String
    let lastService: String
    let lastDate: String
    let daysSince: Int
    let visitCount: Int
    let totalCents: Int
}

/// Quem já veio, não tem nada marcado e está há pelo menos `minDays` dias sem vir.
func buildWinbackList(_ all: [Appointment], todayIso: String, minDays: Int) -> [WinbackClient] {
    guard let today = parseISO(todayIso) else { return [] }
    let groups = Dictionary(grouping: all.filter { !$0.isDeleted && !$0.date.isEmpty }) { phoneKey($0.phone) ?? "" }
    var result: [WinbackClient] = []
    for (key, list) in groups where !key.isEmpty {
        if list.contains(where: { $0.date >= todayIso && !$0.isCompleted }) { continue }
        let past = list.filter { $0.date < todayIso }.sorted { $0.date < $1.date }
        guard let last = past.last, let lastDate = parseISO(last.date) else { continue }
        let days = Calendar.current.dateComponents([.day], from: lastDate, to: today).day ?? 0
        if days < minDays { continue }
        result.append(WinbackClient(
            key: key, name: last.client.isEmpty ? "Cliente" : last.client, phone: last.phone, car: last.car,
            lastService: last.service, lastDate: last.date, daysSince: days, visitCount: past.count,
            totalCents: past.reduce(0) { $0 + $1.priceCents }
        ))
    }
    return result.sorted { $0.daysSince < $1.daysSince }
}

/// "há 7 meses", "há 1 ano e 2 meses", "há 45 dias"
func describeAbsence(_ days: Int) -> String {
    if days < 60 { return "há \(days) dias" }
    let months = Int((Double(days) / 30.4).rounded(.down))
    if months < 12 { return "há \(months) meses" }
    let years = months / 12
    let rest = months % 12
    let yearText = years == 1 ? "1 ano" : "\(years) anos"
    return rest > 0 ? "há \(yearText) e \(rest) \(rest == 1 ? "mês" : "meses")" : "há \(yearText)"
}

func winbackMessage(_ c: WinbackClient) -> String {
    let name = c.name.firstWord
    let greeting = name.isEmpty ? "Olá! " : "Olá, \(name)! "
    let car = c.car.isEmpty ? "você" : "o seu \(c.car)"
    return "\(greeting)Aqui é da \(storeName). Faz um tempinho que não vemos \(car) por aqui 🚗 " +
        "Que tal agendar uma revisão ou troca de óleo? É só responder esta mensagem que a gente encaixa um horário pra você."
}
