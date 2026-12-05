import SwiftUI

/// Formulário de agendamento (novo ou edição), com as mesmas regras do site e do Android:
/// tudo obrigatório menos observações e WhatsApp (que, se preenchido, precisa ser válido).
struct AppointmentFormView: View {
    let existing: Appointment?
    let prefill: Appointment?
    let profile: Profile
    @ObservedObject var store: AgendaStore
    let onSaved: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var client: String
    @State private var phone: String
    @State private var car: String
    @State private var service: String
    @State private var description: String
    @State private var day: Date
    @State private var time: Date
    @State private var hasTime: Bool
    @State private var priceDigits: String
    @State private var sellerId: String
    @State private var missing: Set<String> = []
    @State private var confirmConflict = false
    @State private var saving = false
    @State private var error = ""
    /// Qual seletor está aberto: "date", "time" ou nil.
    @State private var picking: String?

    init(existing: Appointment?, prefill: Appointment?, profile: Profile, store: AgendaStore, onSaved: @escaping (String) -> Void) {
        self.existing = existing
        self.prefill = prefill
        self.profile = profile
        self.store = store
        self.onSaved = onSaved
        let base = existing ?? prefill
        _client = State(initialValue: base?.client ?? "")
        _phone = State(initialValue: base.map { formatPhone($0.phone) } ?? "")
        _car = State(initialValue: base?.car ?? "")
        _service = State(initialValue: base?.service ?? "")
        _description = State(initialValue: existing?.description ?? "")
        _day = State(initialValue: existing.flatMap { parseISO($0.date) } ?? Date())
        let parsedTime: Date? = existing.flatMap { a in
            timeToMinutes(a.time).flatMap { Calendar.current.date(bySettingHour: $0 / 60, minute: $0 % 60, second: 0, of: Date()) }
        }
        _time = State(initialValue: parsedTime ?? Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date())
        _hasTime = State(initialValue: parsedTime != nil)
        _priceDigits = State(initialValue: (existing?.priceCents ?? 0) > 0 ? String(existing!.priceCents) : "")
        _sellerId = State(initialValue: existing?.sellerId ?? "")
    }

    private var isEdit: Bool { existing != nil }
    private var role: Role { profile.role ?? .operacional }
    /// Na edição, só quem pode alterar valor mexe nele (o valor atual é mantido).
    private var canEditPrice: Bool { !isEdit || role.can(.editPrice) }

    private var dateIso: String { isoDay(day) }
    private var timeText: String { hasTime ? hhmm(time) : "" }
    private var cents: Int { Int(priceDigits) ?? 0 }

    /// Vendedores da lista + o atual, mesmo que já tenha sido removido.
    private var sellerOptions: [Seller] {
        if let existing, !existing.sellerId.isEmpty, !store.sellers.contains(where: { $0.id == existing.sellerId }) {
            return store.sellers + [Seller(id: existing.sellerId, name: "\(existing.sellerName) (removido)")]
        }
        return store.sellers
    }
    private var chosenSeller: Seller? { sellerOptions.first { $0.id == sellerId } }

    private var conflicts: [Appointment] {
        findConflicts(store.appointments, date: dateIso, time: timeText, excludeId: existing?.id)
    }
    private var changedSlot: Bool { existing == nil || existing!.date != dateIso || existing!.time != timeText }
    private var showConflicts: Bool { changedSlot && conflicts.count >= capacity }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    field("Cliente", key: "cliente") {
                        TextField("Nome do cliente", text: $client).textInputAutocapitalization(.words)
                    }
                    field("WhatsApp do cliente (opcional)", key: "whatsapp",
                          hint: missing.contains("whatsapp") ? "Digite um celular com DDD." : nil) {
                        TextField("(31) 99999-9999", text: $phone)
                            .keyboardType(.phonePad)
                            .onChange(of: phone) { value in
                                let formatted = formatPhone(value)
                                if cleanPhone(value).count >= 10 && formatted != value { phone = formatted }
                            }
                    }
                    field("Carro", key: "carro") {
                        TextField("Ex.: Gol 2015 prata - ABC-1234", text: $car)
                    }
                    field("Serviço a ser realizado", key: "serviço") {
                        TextField("Ex.: Troca de óleo e filtros", text: $service)
                    }

                    HStack(alignment: .top, spacing: 12) {
                        field("Data", key: "data") {
                            pickerButton(formatDate(day, "EEE, dd/MM/yyyy").capitalizedFirst, icon: "calendar", open: picking == "date") {
                                picking = picking == "date" ? nil : "date"
                            }
                        }
                        field("Horário", key: "horário") {
                            pickerButton(hasTime ? hhmm(time) : "Escolher", icon: "clock", open: picking == "time", placeholder: !hasTime) {
                                picking = picking == "time" ? nil : "time"
                            }
                        }
                    }

                    if picking == "date" {
                        DatePicker("", selection: $day, in: Calendar.current.startOfDay(for: Date()).addingTimeInterval(-86_400 * 365)..., displayedComponents: .date)
                            .datePickerStyle(.graphical)
                            .environment(.locale, ptBR)
                            .padding(8)
                            .background(Brand.tint).clipShape(RoundedRectangle(cornerRadius: 12))
                            .onChange(of: day) { _ in picking = nil; missing.remove("data") }
                    }

                    if picking == "time" {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Toque num horário (em laranja = já tem serviço perto)").font(.system(size: 12)).foregroundColor(Brand.muted)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                                ForEach(slots, id: .self) { slot in
                                    let busy = !findConflicts(store.appointments, date: dateIso, time: slot, excludeId: existing?.id).isEmpty
                                    let on = hasTime && hhmm(time) == slot
                                    Button { setTime(slot) } label: {
                                        Text(slot)
                                            .font(.system(size: 14, weight: on ? .bold : .medium))
                                            .foregroundColor(on ? .white : busy ? Brand.amber : Brand.blue)
                                            .frame(maxWidth: .infinity, minHeight: 38)
                                            .background(on ? Brand.blue : busy ? Brand.amberSoft : Brand.blueSoft)
                                            .clipShape(RoundedRectangle(cornerRadius: 9))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            DatePicker("Outro horário", selection: Binding(get: { time }, set: { time = $0; hasTime = true; missing.remove("horário") }),
                                       displayedComponents: .hourAndMinute)
                                .environment(.locale, ptBR)
                                .font(.system(size: 14))
                        }
                        .padding(12)
                        .background(Brand.tint).clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    if showConflicts {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Já tem serviço perto desse horário").font(.system(size: 14, weight: .bold)).foregroundColor(Color(hex: 0x7A3B00))
                            ForEach(conflicts) { c in
                                Text("\(c.time) · \(c.client.isEmpty ? "Sem nome" : c.client)\(c.car.isEmpty ? "" : " · \(c.car)")")
                                    .font(.system(size: 13)).foregroundColor(Brand.text)
                            }
                        }
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Brand.amberSoft).clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(hex: 0xF6D9A8)))
                    }

                    if canEditPrice {
                        field("Valor", key: "valor") {
                            TextField("R$ 0,00", text: Binding(
                                get: { cents > 0 ? formatBRL(Double(cents) / 100) : "" },
                                set: { value in priceDigits = String(value.filter(\.isNumber).prefix(9)).replacingOccurrences(of: "^0+", with: "", options: .regularExpression) }
                            ))
                            .keyboardType(.numberPad)
                        }
                    } else if let existing, existing.priceCents > 0 {
                        field("Valor", key: "valor") {
                            Text(formatBRL(existing.price)).foregroundColor(Brand.muted).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    field("Vendedor", key: "vendedor") {
                        Menu {
                            ForEach(sellerOptions) { s in
                                Button(s.name) { sellerId = s.id; missing.remove("vendedor") }
                            }
                        } label: {
                            HStack {
                                Text(chosenSeller?.name ?? (sellerOptions.isEmpty ? "Nenhum vendedor cadastrado" : "Selecione"))
                                    .foregroundColor(chosenSeller == nil ? Brand.muted : Brand.ink)
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12)).foregroundColor(Brand.muted)
                            }
                        }
                    }

                    field("Observações (opcional)", key: "obs") {
                        TextField("Detalhes do serviço, peças, etc.", text: $description, axis: .vertical)
                            .lineLimit(3...6)
                            .padding(.vertical, 10)
                    }

                    if !missing.isEmpty {
                        Text("Preencha: " + missing.sorted().joined(separator: ", ") + ".")
                            .font(.footnote).foregroundColor(Brand.danger)
                    }
                    if !error.isEmpty {
                        Text(error).font(.footnote).foregroundColor(Brand.danger)
                    }

                    Button(action: submit) {
                        HStack {
                            if saving { ProgressView().tint(.white) }
                            Text(isEdit ? "Salvar alterações" : "Adicionar agendamento").font(.system(size: 16, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundColor(.white)
                        .background(Brand.blue)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(saving)
                }
                .padding(20)
                .card()
                .padding(16)
            }
            .background(Brand.page.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .animation(.easeInOut(duration: 0.2), value: picking)
            .navigationTitle(isEdit ? "Editar agendamento" : "Novo agendamento")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salvar", action: submit).fontWeight(.semibold).disabled(saving)
                }
            }
            .alert("Horário ocupado", isPresented: $confirmConflict) {
                Button("Voltar", role: .cancel) {}
                Button("Agendar mesmo assim") { save() }
            } message: {
                Text("Já existe serviço marcado perto de \(timeText) nesse dia. Quer agendar mesmo assim?")
            }
        }
    }

    /// Horários de meia em meia hora do expediente.
    private var slots: [String] {
        stride(from: 7 * 60 + 30, through: 18 * 60, by: 30).map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }
    }

    private func setTime(_ slot: String) {
        guard let m = timeToMinutes(slot) else { return }
        time = Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? time
        hasTime = true
        missing.remove("horário")
        picking = nil
    }

    private func pickerButton(_ text: String, icon: String, open: Bool, placeholder: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 14)).foregroundColor(Brand.blue)
                Text(text).foregroundColor(placeholder ? Brand.muted : Brand.ink).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundColor(Brand.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func field<Content: View>(_ label: String, key: String, hint: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        let bad = missing.contains(key)
        return VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 13, weight: .medium)).foregroundColor(Brand.ink)
            content()
                .font(.system(size: 15))
                .padding(.horizontal, 12)
                .frame(minHeight: 46)
                .background(bad ? Brand.dangerSoft : Brand.tint)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(bad ? Brand.danger : Brand.lineStrong, lineWidth: 1))
            if let hint { Text(hint).font(.caption).foregroundColor(Brand.danger) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func submit() {
        var m = Set<String>()
        if client.trimmed.isEmpty { m.insert("cliente") }
        if car.trimmed.isEmpty { m.insert("carro") }
        if service.trimmed.isEmpty { m.insert("serviço") }
        if !hasTime { m.insert("horário") }
        if canEditPrice && cents <= 0 { m.insert("valor") }
        // Agendamentos antigos podem não ter vendedor: na edição só exige se já tinha um.
        let sellerRequired = existing == nil || !(existing?.sellerId.isEmpty ?? true)
        if sellerRequired && chosenSeller == nil { m.insert("vendedor") }
        if !phone.isEmpty && !isValidPhone(phone) { m.insert("whatsapp") }
        missing = m
        guard m.isEmpty else { return }
        if showConflicts { confirmConflict = true; return }
        save()
    }

    private func save() {
        guard !saving else { return }
        let rescheduled = existing != nil && (existing!.date != dateIso || existing!.time != timeText)
        var fields: [String: Any] = [
            "client": client.trimmed,
            "phone": cleanPhone(phone),
            "car": car.trimmed,
            "service": service.trimmed,
            "description": description.trimmed,
            "date": dateIso,
            "time": timeText,
            "sellerId": sellerId,
            "sellerName": (chosenSeller?.name ?? "").replacingOccurrences(of: " (removido)", with: ""),
        ]
        if canEditPrice {
            // priceCents (oficial, inteiro) + price (compatibilidade com o site antigo e o Worker).
            fields["priceCents"] = cents
            fields["price"] = Double(cents) / 100
        }
        if rescheduled, let existing {
            fields["rescheduledFrom"] = ["date": existing.date, "time": existing.time]
        }
        saving = true
        error = ""
        Task {
            do {
                if let existing {
                    try await Repository.update(existing.id, fields: fields, actor: profile, rescheduled: rescheduled)
                    onSaved(rescheduled ? "Agendamento remarcado" : "Alterações salvas")
                } else {
                    try await Repository.create(unitId: store.unitId, fields: fields, actor: profile)
                    onSaved("Agendamento adicionado")
                }
                dismiss()
            } catch {
                saving = false
                self.error = "Não foi possível salvar. Confira a internet e tente de novo."
            }
        }
    }
}
