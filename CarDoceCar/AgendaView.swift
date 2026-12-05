import SwiftUI

enum AgendaTab: String, CaseIterable, Identifiable {
    case today = "Hoje", upcoming = "Próximos", overdue = "Atrasados", done = "Feitos", all = "Todos"
    var id: String { rawValue }

    var empty: String {
        switch self {
        case .today: return "Nenhum agendamento para hoje."
        case .upcoming: return "Nenhum agendamento futuro."
        case .overdue: return "Tudo em dia! Nenhum agendamento passado sem confirmação."
        case .done: return "Nenhum serviço concluído ainda."
        case .all: return "Nenhum agendamento ainda. Adicione o primeiro."
        }
    }

    func matches(_ a: Appointment, today: String) -> Bool {
        switch self {
        case .today: return a.date == today
        case .upcoming: return !a.isCompleted && a.date > today
        case .overdue: return !a.isCompleted && a.date < today
        case .done: return a.isCompleted
        case .all: return true
        }
    }
}

/// O que está aberto por cima da agenda.
enum Sheet: Identifiable {
    case new(prefill: Appointment?)
    case newAt(date: String, time: String)
    case edit(Appointment)
    case detail(String)
    case reports, sellers, users, security
    case winback
    case trash
    case notifications
    var id: String {
        switch self {
        case .new: return "new"
        case .newAt(let d, let t): return "new-\(d)-\(t)"
        case .edit(let a): return "edit-\(a.id)"
        case .detail(let id): return "detail-\(id)"
        case .reports: return "reports"
        case .sellers: return "sellers"
        case .users: return "users"
        case .security: return "security"
        case .winback: return "winback"
        case .trash: return "trash"
        case .notifications: return "notifications"
        }
    }
}

// Tira acentos e maiúsculas para a busca ignorar "São" x "sao".
private func normalize(_ text: String) -> String {
    text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: ptBR)
}

struct AgendaView: View {
    let profile: Profile
    @EnvironmentObject private var session: Session
    @StateObject private var store: AgendaStore
    @ObservedObject private var notifier = Notifier.shared
    @State private var now = Date()
    @State private var tab: AgendaTab = .today
    @State private var search = ""
    @State private var onlyStarred = false
    @State private var sheet: Sheet?
    @State private var toDelete: Appointment?
    @State private var toResolve: (kind: String, appointment: Appointment)?
    @State private var toast: String?
    @State private var mode: AgendaMode = .list
    @State private var calendarDay = Date()
    @Environment(\.openURL) private var openURL

    private let timer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    init(profile: Profile) {
        self.profile = profile
        _store = StateObject(wrappedValue: AgendaStore(unitId: profile.unitId ?? "", uid: profile.uid))
    }

    private var role: Role { profile.role ?? .operacional }
    private var todayIso: String { isoDay(now) }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let hint = role.hint {
                        Text(hint).font(.system(size: 13)).foregroundColor(Brand.text)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Brand.tint).clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Brand.line))
                    }
                    if notifier.permission != .allowed { notificationsBanner }
                    todayCard
                    requestsPanel
                    if overdueCount > 0 && tab != .overdue && search.trimmed.isEmpty && mode == .list { overdueBanner }
                    modePicker
                    if mode == .list {
                        toolbar
                        if search.trimmed.isEmpty { tabs }
                        content
                    } else {
                        CalendarPanel(
                            mode: mode, store: store, now: now, canCreate: role.can(.create),
                            selectedDay: $calendarDay,
                            onPickSlot: { date, time in sheet = .newAt(date: date, time: time) },
                            onSelect: { sheet = .detail($0.id) },
                            onShowDay: { withAnimation { mode = .day } }
                        )
                    }
                }
                .padding(16)
                .padding(.bottom, 40)
            }
            .refreshable { now = Date() }
            .scrollDismissesKeyboard(.immediately)
        }
        .background(Brand.page.ignoresSafeArea())
        .onReceive(timer) { now = $0 }
        .task { await Notifier.shared.requestIfNeeded() }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .new(let prefill):
                AppointmentFormView(existing: nil, prefill: prefill, profile: profile, store: store, onSaved: showToast)
            case .newAt(let date, let time):
                AppointmentFormView(existing: nil, prefill: nil, profile: profile, store: store, onSaved: showToast,
                                    initialDate: date, initialTime: time)
            case .detail(let id):
                detailSheet(id)
            case .reports:
                ReportsView(unitId: store.unitId)
            case .sellers:
                SellersView(store: store)
            case .users:
                UsersView(profile: profile)
            case .security:
                SecurityView(profile: profile)
            case .edit(let a):
                AppointmentFormView(existing: a, prefill: nil, profile: profile, store: store, onSaved: showToast)
            case .winback:
                WinbackView(profile: profile, store: store)
            case .trash:
                TrashView(profile: profile, store: store)
            case .notifications:
                NotificationsView()
            }
        }
        .alert("Excluir agendamento?", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } })) {
            Button("Cancelar", role: .cancel) { toDelete = nil }
            Button("Excluir", role: .destructive) {
                if let a = toDelete { delete(a) }
                toDelete = nil
            }
        } message: {
            Text("Excluir o agendamento de \"\(toDelete?.client ?? "")\"? Ele vai para a lixeira e pode ser restaurado.")
        }
        .alert("Marcar como resolvido?", isPresented: Binding(get: { toResolve != nil }, set: { if !$0 { toResolve = nil } })) {
            Button("Cancelar", role: .cancel) { toResolve = nil }
            Button("Resolvido") {
                if let item = toResolve { resolve(item.kind, item.appointment) }
                toResolve = nil
            }
        } message: {
            Text(toResolve?.kind == "reschedule"
                 ? "Use quando o cliente vai manter o horário ou desistiu."
                 : "Use quando o cliente desistiu ou já foi atendido.")
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Brand.ink.opacity(0.95))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 20).padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: toast)
    }

    // MARK: Topo

    /// Cabeçalho branco fixo (como o do site): logo, "Novo" e menu da conta.
    private var header: some View {
        HStack(spacing: 10) {
            Image("Logo").resizable().scaledToFit().frame(height: 40)
            VStack(alignment: .leading, spacing: 0) {
                Text("Agendamentos").font(.system(size: 16, weight: .bold)).foregroundColor(Brand.ink)
                Text("Car Doce Car").font(.system(size: 12)).foregroundColor(Brand.muted)
            }
            Spacer(minLength: 8)
            if role.can(.create) {
                Button { sheet = .new(prefill: nil) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus").font(.system(size: 13, weight: .bold))
                        Text("Novo").font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 14).frame(height: 38)
                    .background(Brand.blue)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            Menu {
                Section("\(profile.name.isEmpty ? profile.email : profile.name) · \(role.label)") {
                    if role.can(.edit) {
                        Button { sheet = .winback } label: { Label("Clientes para chamar", systemImage: "person.crop.circle.badge.questionmark") }
                    }
                    if role.can(.delete) {
                        Button { sheet = .trash } label: { Label("Lixeira", systemImage: "trash") }
                    }
                    Button { sheet = .notifications } label: { Label("Notificações", systemImage: "bell.badge") }
                }
                if role.can(.viewReports) {
                    Section("Administrativo") {
                        Button { sheet = .reports } label: { Label("Relatórios", systemImage: "chart.bar.xaxis") }
                        Button { sheet = .sellers } label: { Label("Vendedores", systemImage: "person.2") }
                        Button { sheet = .users } label: { Label("Usuários e acessos", systemImage: "person.badge.key") }
                    }
                }
                Button { sheet = .security } label: { Label("Segurança da conta", systemImage: "lock.shield") }
                Button(role: .destructive) { session.signOut() } label: { Label("Sair", systemImage: "rectangle.portrait.and.arrow.right") }
            } label: {
                Text(initials(profile.name))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 38, height: 38)
                    .background(LinearGradient(colors: [Brand.blue, Color(hex: 0x2A4BC4)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .clipShape(Circle())
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Brand.surface.ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) { Rectangle().fill(Brand.line).frame(height: 1) }
    }

    private func initials(_ name: String) -> String {
        let parts = name.split(separator: " ").prefix(2).compactMap { $0.first }
        return parts.isEmpty ? "?" : String(parts).uppercased()
    }

    // MARK: Números

    private var all: [Appointment] { store.appointments }
    private var todayTotal: Int { all.filter { $0.date == todayIso }.count }
    private var pendingToday: Int { all.filter { $0.date == todayIso && !$0.isCompleted }.count }
    private var overdueCount: Int { all.filter { AgendaTab.overdue.matches($0, today: todayIso) }.count }

    private var visible: [Appointment] {
        let terms = normalize(search).split(separator: " ").map(String.init)
        let list = all.filter { a in
            if onlyStarred && !a.isStarred { return false }
            if !terms.isEmpty {
                let text = normalize([a.client, a.car, a.service, a.sellerName, a.description, a.phone, a.time, a.date,
                                      formatDay(a.date, "dd/MM/yyyy")].joined(separator: " "))
                return terms.allSatisfy { text.contains($0) }
            }
            return tab.matches(a, today: todayIso)
        }
        return tab == .done && terms.isEmpty ? list.reversed() : list
    }

    // MARK: Partes

    private var todayCard: some View {
        let done = todayTotal - pendingToday
        let progress = todayTotal == 0 ? 0 : Double(done) / Double(todayTotal)
        return VStack(alignment: .leading, spacing: 0) {
            Text("HOJE").font(.system(size: 12, weight: .semibold)).tracking(1).foregroundColor(.white.opacity(0.75))
            Text(formatDate(now, "EEEE, dd 'de' MMMM").capitalizedFirst)
                .font(.system(size: 20, weight: .semibold)).foregroundColor(.white).padding(.top, 4)
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text("\(done)").font(.system(size: 34, weight: .semibold)).foregroundColor(.white)
                Text("de \(todayTotal) concluídos").font(.system(size: 13)).foregroundColor(.white.opacity(0.8))
            }
            .padding(.top, 10)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.2))
                    Capsule().fill(Color(hex: 0x4ADE80)).frame(width: geo.size.width * progress)
                }
            }
            .frame(height: 8).padding(.top, 14)
            Text(todayTotal == 0 ? "Nenhum serviço agendado para hoje."
                 : pendingToday == 0 ? "Todos os serviços de hoje foram realizados. 🎉"
                 : pendingToday == 1 ? "Falta 1 serviço para hoje." : "Faltam \(pendingToday) serviços para hoje.")
                .font(.system(size: 13)).foregroundColor(.white.opacity(0.85)).padding(.top, 10)
        }
        .padding(.horizontal, 22).padding(.vertical, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Color(hex: 0x001969), Color(hex: 0x0B2E94)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .shadow(color: Color(hex: 0x001969).opacity(0.22), radius: 10, y: 4)
    }

    @ViewBuilder private var requestsPanel: some View {
        let reschedules = pendingReschedules(all)
        let bookings = pendingBookings(store.bookingRequests, all: all, todayIso: todayIso)
        if !reschedules.isEmpty || !bookings.isEmpty {
            RequestsPanel(
                requests: reschedules, bookings: bookings, now: now,
                canEdit: role.can(.edit), canCreate: role.can(.create),
                onOpen: { url in if let url { openURL(url) } },
                onReschedule: { sheet = .edit($0) },
                onResolve: { toResolve = ("reschedule", $0) },
                onBook: { sheet = .new(prefill: $0) },
                onResolveBooking: { toResolve = ("booking", $0) }
            )
        }
    }

    /// Lista / Dia / Mês.
    private var modePicker: some View {
        HStack(spacing: 4) {
            ForEach(AgendaMode.allCases) { m in
                let on = m == mode
                Button { withAnimation(.easeInOut(duration: 0.2)) { mode = m } } label: {
                    Label(m.rawValue, systemImage: m.icon)
                        .font(.system(size: 13.5, weight: on ? .semibold : .medium))
                        .foregroundColor(on ? .white : Brand.blue)
                        .frame(maxWidth: .infinity).frame(height: 36)
                        .background(on ? Brand.blue : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Brand.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Brand.line))
    }

    /// Cartão completo do agendamento tocado no calendário.
    @ViewBuilder private func detailSheet(_ id: String) -> some View {
        if let a = store.appointments.first(where: { $0.id == id }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Capsule().fill(Brand.lineStrong).frame(width: 40, height: 5).frame(maxWidth: .infinity).padding(.top, 8)
                    Text(formatDay(a.date, "EEEE, dd 'de' MMMM").capitalizedFirst)
                        .font(.system(size: 15, weight: .bold)).foregroundColor(Brand.ink)
                    card(a, fromSheet: true)
                }
                .padding(16)
            }
            .background(Brand.page.ignoresSafeArea())
            .presentationDetents([.medium, .large])
        } else {
            Text("Agendamento não encontrado.").foregroundColor(Brand.muted).presentationDetents([.medium])
        }
    }

    private var notificationsBanner: some View {
        Button { sheet = .notifications } label: {
            HStack(spacing: 12) {
                Image(systemName: "bell.badge.fill").font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 36, height: 36).background(Brand.blue).clipShape(Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ligue as notificações").font(.system(size: 14, weight: .bold)).foregroundColor(Brand.ink)
                    Text("Avisos de novos agendamentos, confirmações e lembretes.").font(.system(size: 12.5)).foregroundColor(Brand.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundColor(Brand.muted)
            }
            .padding(12)
            .background(Brand.blueSoft)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Brand.blueBorder))
        }
        .buttonStyle(.plain)
    }

    private var overdueBanner: some View {
        HStack(spacing: 10) {
            (Text(overdueCount == 1 ? "1 agendamento passou" : "\(overdueCount) agendamentos passaram").bold()
             + Text(" sem confirmação de serviço realizado."))
                .font(.system(size: 14)).foregroundColor(Color(hex: 0x7A3B00))
            Spacer(minLength: 0)
            ActionButton(label: "Revisar", color: Color(hex: 0x7A3B00), background: .white, border: Color(hex: 0xF0C987), bold: true) {
                tab = .overdue; search = ""
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Brand.amberSoft)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(hex: 0xF6D9A8)))
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(Color(hex: 0x8A91A5))
                TextField("Buscar cliente, carro, placa...", text: $search)
                    .font(.system(size: 14))
                    .autocorrectionDisabled()
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(Brand.muted) }
                }
            }
            .padding(.horizontal, 14).frame(height: 44)
            .background(Brand.surface).clipShape(Capsule())
            .overlay(Capsule().stroke(Brand.line))

            Button { onlyStarred.toggle() } label: {
                Image(systemName: onlyStarred ? "star.fill" : "star")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(onlyStarred ? .white : Color(hex: 0xD99A00))
                    .frame(width: 44, height: 44)
                    .background(onlyStarred ? Brand.blue : Brand.surface)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(onlyStarred ? Brand.blue : Brand.line))
            }
            .buttonStyle(.plain)
        }
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(AgendaTab.allCases) { t in
                    let on = t == tab
                    let count = t == .today ? pendingToday : t == .all ? 0 : all.filter { t.matches($0, today: todayIso) }.count
                    Button { tab = t } label: {
                        HStack(spacing: 6) {
                            Text(t.rawValue).font(.system(size: 13.5, weight: on ? .semibold : .medium))
                                .foregroundColor(on ? Brand.blue : Brand.muted)
                            if count > 0 {
                                Text("\(count)").font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(t == .overdue ? .white : Brand.blue)
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(t == .overdue ? Brand.danger : Brand.blueSoft)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(.horizontal, 11).frame(height: 38)
                        .background(on ? Brand.surface : .clear)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                        .shadow(color: on ? Color.black.opacity(0.06) : .clear, radius: 2, y: 1)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
        }
        .background(Color(hex: 0xE9ECF4))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private var content: some View {
        if !store.loaded && !store.failed {
            stateBox("Carregando...", loading: true)
        } else if store.failed && !store.loaded {
            stateBox("Não foi possível carregar os agendamentos.")
        } else if visible.isEmpty {
            stateBox(!search.trimmed.isEmpty ? "Nenhum agendamento encontrado para essa pesquisa."
                     : onlyStarred ? "Nenhum agendamento favorito nesta aba." : tab.empty)
        } else {
            let n = visible.count
            Text("\(n) " + (search.trimmed.isEmpty ? (n == 1 ? "agendamento" : "agendamentos") : (n == 1 ? "resultado" : "resultados")))
                .font(.system(size: 12)).foregroundColor(Brand.muted)
            ForEach(groups, id: \.date) { group in
                HStack {
                    Text(group.title).font(.system(size: 15, weight: .bold)).foregroundColor(Brand.ink)
                    if !group.subtitle.isEmpty {
                        Text(group.subtitle).font(.system(size: 13)).foregroundColor(Brand.muted).lineLimit(1)
                    }
                    Spacer()
                    Text("\(group.items.count)").font(.system(size: 12, weight: .medium)).foregroundColor(Brand.muted)
                        .padding(.horizontal, 9).padding(.vertical, 1)
                        .background(Color(hex: 0xE6E9F2)).clipShape(Capsule())
                }
                .padding(.top, 10)
                ForEach(group.items) { a in card(a) }
            }
        }
    }

    private struct DayGroup {
        let date: String, title: String, subtitle: String
        let items: [Appointment]
    }

    private var groups: [DayGroup] {
        var order: [String] = []
        var byDate: [String: [Appointment]] = [:]
        for a in visible {
            if byDate[a.date] == nil { order.append(a.date) }
            byDate[a.date, default: []].append(a)
        }
        let today = parseISO(todayIso) ?? now
        return order.map { date in
            let items = byDate[date] ?? []
            guard let day = parseISO(date) else { return DayGroup(date: date, title: "Sem data", subtitle: "", items: items) }
            let full = formatDay(date, "EEEE, dd 'de' MMMM").capitalizedFirst
            let diff = Calendar.current.dateComponents([.day], from: today, to: day).day ?? 99
            switch diff {
            case 0: return DayGroup(date: date, title: "Hoje", subtitle: full, items: items)
            case 1: return DayGroup(date: date, title: "Amanhã", subtitle: full, items: items)
            case -1: return DayGroup(date: date, title: "Ontem", subtitle: full, items: items)
            default: return DayGroup(date: date, title: full, subtitle: formatDay(date, "yyyy"), items: items)
            }
        }
    }

    private func stateBox(_ message: String, loading: Bool = false) -> some View {
        VStack(spacing: 12) {
            if loading { ProgressView().tint(Brand.blue) } else {
                Image(systemName: "calendar").font(.system(size: 36)).foregroundColor(Color(hex: 0x9AA6CF))
            }
            Text(message).font(.system(size: 14)).foregroundColor(Brand.muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20).padding(.vertical, 48)
        .background(Brand.tint)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Brand.blueBorder))
    }

    private func card(_ a: Appointment, fromSheet: Bool = false) -> some View {
        AppointmentCard(
            a: a, todayIso: todayIso, now: now,
            actions: CardActions(
                onToggleComplete: role.can(.complete) ? { toggleComplete(a) } : nil,
                onToggleStar: role.can(.star) ? { toggleStar(a) } : nil,
                onEdit: role.can(.edit) ? { sheet = .edit(a) } : nil,
                onDelete: role.can(.delete) ? {
                    if fromSheet {
                        sheet = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { toDelete = a }
                    } else {
                        toDelete = a
                    }
                } : nil,
                onWhatsApp: isValidPhone(a.phone) ? { if let url = whatsAppURL(a.phone, confirmMessage(a)) { openURL(url) } } : nil,
                onSendReminder: role.can(.edit) && isValidPhone(a.phone) ? { sendReminder(a) } : nil
            )
        )
    }

    // MARK: Ações

    private func showToast(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if toast == text { toast = nil }
        }
    }

    private func run(_ failMessage: String, _ work: @escaping () async throws -> Void) {
        Task {
            do { try await work() } catch { showToast(failMessage) }
        }
    }

    private func toggleComplete(_ a: Appointment) {
        run("Não foi possível atualizar o agendamento.") {
            try await Repository.setCompleted(a.id, !a.isCompleted, actor: profile)
            if !a.isCompleted { showToast("Serviço marcado como realizado") }
        }
    }

    private func toggleStar(_ a: Appointment) {
        run("Não foi possível salvar a alteração.") {
            try await Repository.setStarred(a.id, !a.isStarred, actor: profile)
        }
    }

    private func delete(_ a: Appointment) {
        run("Não foi possível excluir o agendamento.") {
            try await Repository.moveToTrash(a.id, actor: profile)
            showToast("Agendamento movido para a lixeira")
            await Repository.notify(a.id, event: "cancelled")
        }
    }

    private func resolve(_ kind: String, _ a: Appointment) {
        run("Não foi possível salvar. Tente de novo.") {
            if kind == "reschedule" {
                try await Repository.resolveReschedule(a, actor: profile)
            } else {
                try await Repository.resolveBooking(a.id, actor: profile)
            }
        }
    }

    private func sendReminder(_ a: Appointment) {
        showToast("Enviando lembrete pelo WhatsApp...")
        Task {
            let error = await Repository.sendClientReminder(a.id)
            showToast(error == nil
                      ? "Lembrete enviado para \(a.client.isEmpty ? "o cliente" : a.client) pelo WhatsApp."
                      : "Não foi possível enviar o lembrete: \(error!)")
        }
    }
}

// MARK: - Quadro de pedidos

/// Quadro no topo da agenda com o que os clientes pediram pelo WhatsApp (igual ao site).
struct RequestsPanel: View {
    let requests: [Appointment]
    let bookings: [Appointment]
    let now: Date
    let canEdit: Bool
    let canCreate: Bool
    let onOpen: (URL?) -> Void
    let onReschedule: (Appointment) -> Void
    let onResolve: (Appointment) -> Void
    let onBook: (Appointment) -> Void
    let onResolveBooking: (Appointment) -> Void

    private let ink = Color(hex: 0x7A3B00)

    private var title: String {
        if bookings.isEmpty { return requests.count == 1 ? "1 cliente pediu para reagendar" : "\(requests.count) clientes pediram para reagendar" }
        if requests.isEmpty { return bookings.count == 1 ? "1 cliente quer agendar" : "\(bookings.count) clientes querem agendar" }
        return "\(requests.count + bookings.count) pedidos de clientes pelo WhatsApp"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Text("📅").font(.system(size: 20))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .bold)).foregroundColor(ink)
                    Text("Pelo WhatsApp. Ao remarcar ou agendar, o pedido sai daqui sozinho.")
                        .font(.system(size: 12.5)).foregroundColor(Color(hex: 0x8A5A20))
                }
            }

            ForEach(requests) { a in
                row(a, tag: "Reagendar", tagColor: ink, tagBg: Brand.amberSoft,
                    details: [a.car, a.service].filter { !$0.isEmpty }.joined(separator: " · "),
                    meta: Text("Era ") + Text(slot(a)).bold().foregroundColor(ink)
                        + Text(a.whatsApp.confirmationAt.map { " · pediu \(describeAgo($0, now: now))" } ?? "")) {
                    if isValidPhone(a.phone) { callButton(whatsAppURL(a.phone, rescheduleMessage(a))) }
                    if canEdit {
                        ActionButton(label: "Remarcar", systemImage: "pencil", color: .white, background: Brand.amber, bold: true) { onReschedule(a) }
                        resolveButton { onResolve(a) }
                    }
                }
            }

            ForEach(bookings) { a in
                let details = [a.car, a.service].filter { !$0.isEmpty }.joined(separator: " · ")
                row(a, tag: "Quer agendar", tagColor: Color(hex: 0x0F6A3A), tagBg: Color(hex: 0xE8F8EE),
                    details: details.isEmpty ? "" : "Último serviço: \(details)",
                    meta: Text("Atendido em ") + Text(formatDay(a.date, "dd/MM")).bold().foregroundColor(ink)
                        + Text(a.whatsApp.postSaleReplyAt.map { " · pediu \(describeAgo($0, now: now)) pelo pós-venda" } ?? "")) {
                    if isValidPhone(a.phone) { callButton(whatsAppURL(a.phone, bookingMessage(a))) }
                    if canCreate {
                        ActionButton(label: "Agendar", systemImage: "plus", color: .white, background: Brand.amber, bold: true) { onBook(a) }
                    }
                    if canEdit { resolveButton { onResolveBooking(a) } }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: 0xFFFAF2))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(hex: 0xF6D9A8)))
    }

    private func slot(_ a: Appointment) -> String {
        let day = formatDay(a.date, "EEE, dd/MM").capitalizedFirst
        return a.time.isEmpty ? day : "\(day) às \(a.time)"
    }

    private func row<Buttons: View>(_ a: Appointment, tag: String, tagColor: Color, tagBg: Color, details: String, meta: Text,
                                    @ViewBuilder buttons: () -> Buttons) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Divider().overlay(Color(hex: 0xF3E2C4)).padding(.vertical, 8)
            HStack(spacing: 6) {
                Text(a.client.isEmpty ? "Cliente" : a.client).font(.system(size: 15, weight: .semibold)).foregroundColor(Brand.ink)
                Pill(text: tag, color: tagColor, background: tagBg)
            }
            if !details.isEmpty { Text(details).font(.system(size: 13)).foregroundColor(Brand.text) }
            meta.font(.system(size: 12.5)).foregroundColor(Brand.muted)
            HStack(spacing: 6) { buttons() }.padding(.top, 6)
        }
    }

    private func callButton(_ url: URL?) -> some View {
        ActionButton(label: "Chamar", systemImage: "message.fill", color: Brand.whats, background: Brand.whatsSoft, bold: true) { onOpen(url) }
    }

    private func resolveButton(_ action: @escaping () -> Void) -> some View {
        ActionButton(label: "Resolvido", color: ink, background: .white, border: Color(hex: 0xF0C987), bold: true, action: action)
    }
}
