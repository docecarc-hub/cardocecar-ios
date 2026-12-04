import SwiftUI

/// "Clientes para chamar": quem já veio e sumiu, para chamar de volta pelo WhatsApp.
struct WinbackView: View {
    let profile: Profile
    @ObservedObject var store: AgendaStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var history: [Appointment] = []
    @State private var loading = true
    @State private var failed = false
    @State private var minDays = 90

    private let filters = [90, 180, 365]
    /// Quem foi chamado há menos disso some da lista.
    private let hideCalledDays = 30.0

    private var clients: [WinbackClient] {
        let today = isoDay(Date())
        return buildWinbackList(history, todayIso: today, minDays: minDays).filter { c in
            guard let called = store.winbackCalls[c.key] else { return true }
            return Date().timeIntervalSince(called.0) > hideCalledDays * 86_400
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text("Clientes que já vieram, não têm nada marcado e estão sumidos. Toque em Chamar para mandar uma mensagem pelo WhatsApp.")
                        .font(.system(size: 13)).foregroundColor(Brand.muted)

                    Picker("Sem vir há", selection: $minDays) {
                        ForEach(filters, id: \.self) { days in
                            Text(days == 365 ? "+ 1 ano" : "+ \(days / 30) meses").tag(days)
                        }
                    }
                    .pickerStyle(.segmented)

                    if loading {
                        ProgressView().tint(Brand.blue).frame(maxWidth: .infinity).padding(.vertical, 40)
                    } else if failed {
                        empty("Não foi possível carregar os clientes.")
                    } else if clients.isEmpty {
                        empty("Nenhum cliente sumido nesse período. 👏")
                    } else {
                        Text("\(clients.count) \(clients.count == 1 ? "cliente" : "clientes")").font(.system(size: 12)).foregroundColor(Brand.muted)
                        ForEach(clients) { row($0) }
                    }
                }
                .padding(16)
            }
            .background(Brand.page.ignoresSafeArea())
            .navigationTitle("Clientes para chamar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
            .task { await load() }
        }
    }

    private func load() async {
        let start = isoDay(Calendar.current.date(byAdding: .year, value: -3, to: Date()) ?? Date())
        let end = isoDay(Calendar.current.date(byAdding: .year, value: 2, to: Date()) ?? Date())
        do {
            history = try await Repository.fetchBetween(unitId: store.unitId, start: start, end: end)
        } catch {
            failed = true
        }
        loading = false
    }

    private func row(_ c: WinbackClient) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(c.name).font(.system(size: 16, weight: .semibold)).foregroundColor(Brand.ink)
                Spacer()
                Pill(text: describeAbsence(c.daysSince), color: Color(hex: 0x7A3B00), background: Brand.amberSoft)
            }
            let details = [c.car, c.lastService].filter { !$0.isEmpty }.joined(separator: " · ")
            if !details.isEmpty { Text(details).font(.system(size: 14)).foregroundColor(Brand.text) }
            Text("Última vez em \(formatDay(c.lastDate, "dd/MM/yyyy")) · \(c.visitCount) \(c.visitCount == 1 ? "visita" : "visitas")" +
                 (c.totalCents > 0 ? " · \(formatBRL(Double(c.totalCents) / 100))" : ""))
                .font(.system(size: 12.5)).foregroundColor(Brand.muted)
            Text(formatPhone(c.phone)).font(.system(size: 13)).foregroundColor(Brand.muted)
            ActionButton(label: "Chamar no WhatsApp", systemImage: "message.fill", color: .white, background: Brand.whats, bold: true, fullWidth: true) {
                if let url = whatsAppURL(c.phone, winbackMessage(c)) { openURL(url) }
                Task { try? await Repository.markWinbackCalled(unitId: store.unitId, key: c.key, actor: profile) }
            }
            .padding(.top, 4)
        }
        .padding(14)
        .card()
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.system(size: 14)).foregroundColor(Brand.muted)
            .frame(maxWidth: .infinity).padding(.vertical, 40)
            .background(Brand.tint).clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

/// Lixeira: agendamentos excluídos, com restaurar e excluir de vez.
struct TrashView: View {
    let profile: Profile
    @ObservedObject var store: AgendaStore
    @Environment(\.dismiss) private var dismiss
    @State private var toRemove: Appointment?
    @State private var error = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if !error.isEmpty { Text(error).font(.footnote).foregroundColor(Brand.danger) }
                    if store.trash.isEmpty {
                        Text("A lixeira está vazia.").font(.system(size: 14)).foregroundColor(Brand.muted)
                            .frame(maxWidth: .infinity).padding(.vertical, 40)
                            .background(Brand.tint).clipShape(RoundedRectangle(cornerRadius: 14))
                    } else {
                        ForEach(store.trash) { row($0) }
                    }
                }
                .padding(16)
            }
            .background(Brand.page.ignoresSafeArea())
            .navigationTitle("Lixeira")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
            .alert("Excluir de vez?", isPresented: Binding(get: { toRemove != nil }, set: { if !$0 { toRemove = nil } })) {
                Button("Cancelar", role: .cancel) { toRemove = nil }
                Button("Excluir de vez", role: .destructive) {
                    if let a = toRemove {
                        Task {
                            do { try await Repository.removeForever(a.id) } catch { self.error = "Não foi possível excluir." }
                        }
                    }
                    toRemove = nil
                }
            } message: {
                Text("O agendamento de \"\(toRemove?.client ?? "")\" será apagado para sempre. Não dá para desfazer.")
            }
        }
    }

    private func row(_ a: Appointment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(a.client.isEmpty ? "Sem nome" : a.client).font(.system(size: 16, weight: .semibold)).foregroundColor(Brand.ink)
            Text("\(formatDay(a.date, "dd/MM/yyyy"))\(a.time.isEmpty ? "" : " às \(a.time)")" +
                 [a.car, a.service].filter { !$0.isEmpty }.map { " · \($0)" }.joined())
                .font(.system(size: 13)).foregroundColor(Brand.text)
            if let at = a.deletedAt {
                Text("Excluído \(describeAgo(at))\(a.deletedByName.isEmpty ? "" : " por \(a.deletedByName)")")
                    .font(.system(size: 12.5)).foregroundColor(Brand.muted)
            }
            HStack(spacing: 8) {
                ActionButton(label: "Restaurar", systemImage: "arrow.uturn.backward", color: Brand.blue, background: Brand.blueSoft, bold: true) {
                    Task {
                        do {
                            try await Repository.restore(a.id, actor: profile)
                            await Repository.notify(a.id, event: "restored")
                        } catch { self.error = "Não foi possível restaurar." }
                    }
                }
                ActionButton(label: "Excluir de vez", systemImage: "trash", color: Brand.danger, background: Brand.dangerSoft) { toRemove = a }
            }
            .padding(.top, 4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}
