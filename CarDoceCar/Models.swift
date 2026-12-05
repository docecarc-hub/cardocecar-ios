import Foundation
import FirebaseFirestore

// Mesmos dados e regras do site e do app Android. Quem protege de verdade é o firestore.rules.

enum Action { case create, edit, editPrice, complete, star, delete, viewReports }

enum Role: String {
    case admin, vendedor, operacional

    var label: String {
        switch self {
        case .admin: return "Administrativo"
        case .vendedor: return "Vendedor"
        case .operacional: return "Operacional"
        }
    }

    var hint: String? {
        switch self {
        case .admin: return nil
        case .vendedor: return "Você pode lançar e editar as informações básicas. Valor, exclusão e conclusão de serviço ficam com o Administrativo."
        case .operacional: return "Acesso somente para visualização."
        }
    }

    func can(_ action: Action) -> Bool {
        switch self {
        case .admin: return true
        case .vendedor: return action == .create || action == .edit
        case .operacional: return false
        }
    }
}

struct Profile: Equatable {
    let uid: String
    let name: String
    let email: String
    let role: Role?
    let unitId: String?
    let active: Bool

    var isValid: Bool { role != nil && !(unitId ?? "").isEmpty }

    init(uid: String, data: [String: Any]) {
        self.uid = uid
        name = data["name"] as? String ?? ""
        email = data["email"] as? String ?? ""
        role = Role(rawValue: data["role"] as? String ?? "")
        unitId = data["unitId"] as? String
        active = (data["active"] as? Bool) != false
    }
}

struct ClientWhatsApp: Equatable {
    var reminderFor = ""
    var reminderStatus = ""
    var reminderError = ""
    var reminderSentAt: Date?
    var confirmation = ""
    var confirmationFor = ""
    var confirmationAt: Date?
    var rescheduleResolvedFor = ""
    var postSaleReply = ""
    var postSaleReplyAt: Date?
    var postSaleResolved = false
}

struct Appointment: Identifiable, Equatable {
    let id: String
    var client: String
    var phone: String
    var car: String
    var service: String
    var description: String
    /// yyyy-MM-dd
    var date: String
    /// HH:mm
    var time: String
    var priceCents: Int
    var sellerId: String
    var sellerName: String
    var isStarred: Bool
    var isCompleted: Bool
    var isDeleted: Bool
    var completedAt: Date?
    var deletedAt: Date?
    var deletedByName: String
    var createdBy: String
    var createdByName: String
    var updatedBy: String
    var updatedByName: String
    var deletedBy: String
    var whatsApp: ClientWhatsApp

    var price: Double { Double(priceCents) / 100 }
    /// "yyyy-MM-dd HH:mm": o lembrete e a resposta só valem para este horário.
    var slotKey: String { "\(date) \(time)" }

    init(id: String, data: [String: Any]) {
        func text(_ key: String) -> String { data[key] as? String ?? "" }
        func date(_ key: String) -> Date? {
            if let stamp = data[key] as? Timestamp { return stamp.dateValue() }
            if let string = data[key] as? String { return ISO8601DateFormatter().date(from: string) }
            return nil
        }
        self.id = id
        // Agendamentos antigos só tinham "title": usamos como cliente.
        let client = text("client")
        self.client = client.isEmpty ? text("title") : client
        phone = text("phone")
        car = text("car")
        service = text("service")
        description = text("description")
        self.date = text("date")
        time = text("time")
        // Oficial é "priceCents" (inteiro); os antigos só têm "price" (decimal).
        if let cents = data["priceCents"] as? Int {
            priceCents = cents
        } else if let cents = data["priceCents"] as? Int64 {
            priceCents = Int(cents)
        } else if let price = data["price"] as? Double {
            priceCents = Int((price * 100).rounded())
        } else if let price = data["price"] as? Int {
            priceCents = price * 100
        } else {
            priceCents = 0
        }
        sellerId = text("sellerId")
        sellerName = text("sellerName")
        isStarred = data["isStarred"] as? Bool == true
        isCompleted = data["isCompleted"] as? Bool == true
        isDeleted = data["isDeleted"] as? Bool == true
        completedAt = date("completedAt")
        deletedAt = date("deletedAt")
        deletedByName = text("deletedByName")
        createdBy = text("createdBy")
        createdByName = text("createdByName")
        updatedBy = text("updatedBy")
        updatedByName = text("updatedByName")
        deletedBy = text("deletedBy")
        whatsApp = ClientWhatsApp(
            reminderFor: text("clientReminderFor"),
            reminderStatus: text("clientReminderStatus"),
            reminderError: text("clientReminderError"),
            reminderSentAt: date("clientReminderSentAt"),
            confirmation: text("clientConfirmation"),
            confirmationFor: text("clientConfirmationFor"),
            confirmationAt: date("clientConfirmationAt"),
            rescheduleResolvedFor: text("rescheduleResolvedFor"),
            postSaleReply: text("postSaleReply"),
            postSaleReplyAt: date("postSaleReplyAt"),
            postSaleResolved: data["postSaleResolved"] as? Bool == true
        )
    }
}

struct Seller: Identifiable, Equatable {
    let id: String
    let name: String
}

// MARK: - Formatos

let ptBR = Locale(identifier: "pt_BR")

func formatBRL(_ value: Double) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .currency
    formatter.locale = ptBR
    return formatter.string(from: NSNumber(value: value)) ?? "R$ \(value)"
}

private let isoFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter
}()

private let hhmmFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "HH:mm"
    return formatter
}()

func isoDay(_ date: Date) -> String { isoFormatter.string(from: date) }
func parseISO(_ text: String) -> Date? { isoFormatter.date(from: text) }
func hhmm(_ date: Date) -> String { hhmmFormatter.string(from: date) }

/// Data em português com o padrão dado, ex.: "EEEE, dd 'de' MMMM".
func formatDay(_ iso: String, _ pattern: String) -> String {
    guard let date = parseISO(iso) else { return iso }
    let formatter = DateFormatter()
    formatter.locale = ptBR
    formatter.dateFormat = pattern
    return formatter.string(from: date)
}

func formatDate(_ date: Date, _ pattern: String) -> String {
    let formatter = DateFormatter()
    formatter.locale = ptBR
    formatter.dateFormat = pattern
    return formatter.string(from: date)
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var firstWord: String { trimmed.split(separator: " ").first.map(String.init) ?? "" }
}

// MARK: - Telefone / WhatsApp

let storeName = "Car Doce Car"

/// Guarda só dígitos: "(11) 98765-4321" -> "11987654321".
func cleanPhone(_ text: String) -> String { String(text.filter(\.isNumber).prefix(13)) }

/// "11987654321" -> "(11) 98765-4321".
func formatPhone(_ phone: String) -> String {
    let digits = cleanPhone(phone)
    let local = digits.count > 11 && digits.hasPrefix("55") ? String(digits.dropFirst(2)) : digits
    let chars = Array(local)
    if chars.count == 11 { return "(\(String(chars[0..<2]))) \(String(chars[2..<7]))-\(String(chars[7...]))" }
    if chars.count == 10 { return "(\(String(chars[0..<2]))) \(String(chars[2..<6]))-\(String(chars[6...]))" }
    return digits
}

/// Celular brasileiro com DDD (10 ou 11 dígitos), com ou sem o 55 na frente.
func isValidPhone(_ phone: String) -> Bool {
    let d = cleanPhone(phone)
    return d.count == 10 || d.count == 11 || (d.hasPrefix("55") && (d.count == 12 || d.count == 13))
}

private func international(_ phone: String) -> String {
    let digits = cleanPhone(phone)
    return digits.count <= 11 ? "55\(digits)" : digits
}

func whatsAppURL(_ phone: String, _ text: String) -> URL? {
    var allowed = CharacterSet.urlQueryAllowed
    allowed.remove(charactersIn: "&+=?")
    let encoded = text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    return URL(string: "https://wa.me/\(international(phone))?text=\(encoded)")
}

/// Mesmo cliente com o telefone escrito de jeitos diferentes: DDD + 8 últimos dígitos.
func phoneKey(_ phone: String) -> String? {
    guard isValidPhone(phone) else { return nil }
    var digits = cleanPhone(phone)
    if digits.count > 11 && digits.hasPrefix("55") { digits = String(digits.dropFirst(2)) }
    return String(digits.prefix(2)) + String(digits.suffix(8))
}

/// Texto pronto: confirmação (antes do serviço) ou "carro pronto" (depois).
func confirmMessage(_ a: Appointment) -> String {
    let name = a.client.firstWord
    let greeting = name.isEmpty ? "Olá! " : "Olá, \(name)! "
    let car = a.car.isEmpty ? "" : " do \(a.car)"
    if a.isCompleted {
        return "\(greeting)Aqui é da \(storeName). O serviço\(car) foi concluído e o carro já está pronto para retirada. Qualquer dúvida, é só responder esta mensagem."
    }
    let day = parseISO(a.date) != nil ? formatDay(a.date, "EEEE, dd/MM") : ""
    let whenText = [day, a.time.isEmpty ? "" : "às \(a.time)"].filter { !$0.isEmpty }.joined(separator: " ")
    let service = a.service.isEmpty ? "" : " de \(a.service)"
    return "\(greeting)Aqui é da \(storeName). Passando para confirmar o seu agendamento\(service)\(car)" +
        (whenText.isEmpty ? "" : " para \(whenText)") + ". Podemos confirmar? Qualquer dúvida, é só responder esta mensagem."
}

func rescheduleMessage(_ a: Appointment) -> String {
    let name = a.client.firstWord
    let greeting = name.isEmpty ? "Olá! " : "Olá, \(name)! "
    let service = a.service.isEmpty ? "" : " de \(a.service)"
    let car = a.car.isEmpty ? "" : " do \(a.car)"
    let day = parseISO(a.date) != nil ? formatDay(a.date, "EEEE, dd/MM") : ""
    let whenText = [day, a.time.isEmpty ? "" : "às \(a.time)"].filter { !$0.isEmpty }.joined(separator: " ")
    return "\(greeting)Aqui é da \(storeName). Vimos que você pediu para remarcar o horário\(service)\(car)" +
        (whenText.isEmpty ? "" : " (\(whenText))") + ". Vamos combinar um novo horário?"
}

func bookingMessage(_ a: Appointment) -> String {
    let name = a.client.firstWord
    let greeting = name.isEmpty ? "Olá! " : "Olá, \(name)! "
    let car = a.car.isEmpty ? "" : " para o seu \(a.car)"
    return "\(greeting)Aqui é da \(storeName). Vimos que você quer agendar um horário\(car). Qual dia e horário ficam melhores pra você?"
}

// MARK: - Conflito de horário

let windowMinutes = 60
let capacity = 1

func timeToMinutes(_ time: String) -> Int? {
    let parts = time.split(separator: ":")
    guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
    return h * 60 + m
}

/// Agendamentos em aberto no mesmo dia e perto do horário escolhido (menos o próprio, ao editar).
func findConflicts(_ all: [Appointment], date: String, time: String, excludeId: String?) -> [Appointment] {
    guard let target = timeToMinutes(time), !date.isEmpty else { return [] }
    return all.filter {
        guard $0.id != excludeId, $0.date == date, !$0.isCompleted, let other = timeToMinutes($0.time) else { return false }
        return abs(other - target) < windowMinutes
    }.sorted { $0.time < $1.time }
}
