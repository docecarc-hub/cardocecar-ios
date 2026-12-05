import SwiftUI

// Relatórios: pela data do serviço ("date"), não pela data em que foi lançado (igual ao site e ao Android).

struct Summary {
    var count = 0
    var doneCount = 0
    var revenue = 0.0
    var openValue = 0.0
    var total = 0.0
    var averageTicket = 0.0
}

struct GroupRow: Identifiable {
    var id: String { key }
    let key: String
    let label: String
    let summary: Summary
}

struct MonthReport {
    let summary: Summary
    let previous: Summary
    let bySeller: [GroupRow]
    let byService: [GroupRow]
}

func summarize(_ list: [Appointment]) -> Summary {
    let done = list.filter(\.isCompleted)
    let doneCents = done.reduce(0) { $0 + $1.priceCents }
    let openCents = list.filter { !$0.isCompleted }.reduce(0) { $0 + $1.priceCents }
    return Summary(
        count: list.count,
        doneCount: done.count,
        revenue: Double(doneCents) / 100,
        openValue: Double(openCents) / 100,
        total: Double(doneCents + openCents) / 100,
        averageTicket: done.isEmpty ? 0 : (Double(doneCents) / Double(done.count)).rounded() / 100
    )
}

/// "Troca de Óleo " e "troca de oleo" contam como o mesmo serviço.
private func serviceKey(_ text: String) -> String {
    text.trimmed.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: ptBR)
        .split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

private func groupRows(_ list: [Appointment], key: (Appointment) -> String, label: (Appointment) -> String) -> [GroupRow] {
    Dictionary(grouping: list, by: key).map { k, items in GroupRow(key: k, label: label(items[0]), summary: summarize(items)) }
}

func buildMonthReport(_ all: [Appointment], month: String, previousMonth: String) -> MonthReport {
    let list = all.filter { $0.date.hasPrefix("\(month)-") }
    let bySeller = groupRows(list, key: { $0.sellerId.isEmpty ? $0.sellerName : $0.sellerId },
                             label: { $0.sellerName.trimmed.isEmpty ? "Sem vendedor" : $0.sellerName })
        .sorted { ($0.summary.total, $0.summary.count) > ($1.summary.total, $1.summary.count) }
    let byService = groupRows(list, key: { serviceKey($0.service).isEmpty ? "—" : serviceKey($0.service) },
                              label: { $0.service.trimmed.isEmpty ? "Sem serviço informado" : $0.service.trimmed })
        .sorted { ($0.summary.count, $0.summary.total) > ($1.summary.count, $1.summary.total) }
    return MonthReport(summary: summarize(list), previous: summarize(all.filter { $0.date.hasPrefix("\(previousMonth)-") }),
                       bySeller: bySeller, byService: Array(byService.prefix(10)))
}

/// Variação percentual (nil quando não dá para comparar).
func percentChange(_ current: Double, _ before: Double) -> Int? {
    before > 0 ? Int(((current - before) / before * 100).rounded()) : nil
}

/// Relatórios do mês: faturamento, ticket médio, por vendedor e serviços mais feitos.
struct ReportsView: View {
    let unitId: String
    @Environment(\.dismiss) private var dismiss
    @State private var month = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date())) ?? Date()
    @State private var data: [Appointment]?
    @State private var failed = false

    private var previous: Date { Calendar.current.date(byAdding: .month, value: -1, to: month) ?? month }
    private var monthKey: String { String(isoDay(month).prefix(7)) }
    private var isCurrentOrFuture: Bool { monthKey >= String(isoDay(Date()).prefix(7)) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    monthSwitcher
                    if failed {
                        Text("Não foi possível carregar o relatório.").foregroundColor(Brand.danger)
                    } else if let data {
                        content(buildMonthReport(data, month: monthKey, previousMonth: String(isoDay(previous).prefix(7))))
                    } else {
                        ProgressView().tint(Brand.blue).frame(maxWidth: .infinity).padding(.vertical, 50)
                    }
                }
                .padding(16)
            }
            .background(Brand.page.ignoresSafeArea())
            .navigationTitle("Relatórios")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } } }
            .task(id: monthKey) { await load() }
        }
    }

    private func load() async {
        data = nil
        failed = false
        let end = Calendar.current.date(byAdding: DateComponents(month: 1, day: -1), to: month) ?? month
        do {
            data = try await Repository.fetchBetween(unitId: unitId, start: isoDay(previous), end: isoDay(end))
        } catch {
            failed = true
        }
    }

    private var monthSwitcher: some View {
        HStack {
            Button { month = previous } label: {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).frame(width: 40, height: 40)
            }
            Spacer()
            Text(formatDate(month, "MMMM 'de' yyyy").capitalizedFirst).font(.system(size: 17, weight: .bold)).foregroundColor(Brand.ink)
            Spacer()
            Button { month = Calendar.current.date(byAdding: .month, value: 1, to: month) ?? month } label: {
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold)).frame(width: 40, height: 40)
            }
        }
        .foregroundColor(Brand.blue)
        .padding(.horizontal, 6)
        .card()
    }

    @ViewBuilder private func content(_ report: MonthReport) -> some View {
        let s = report.summary
        // Destaque: faturado.
        VStack(alignment: .leading, spacing: 6) {
            Text("FATURADO (CONCLUÍDOS)").font(.system(size: 11.5, weight: .semibold)).tracking(0.8).foregroundColor(.white.opacity(0.75))
            Text(formatBRL(s.revenue)).font(.system(size: 32, weight: .bold)).foregroundColor(.white).minimumScaleFactor(0.6).lineLimit(1)
            if let change = percentChange(s.revenue, report.previous.revenue) {
                changeLabel(change, onDark: true)
            }
            let progress = s.total > 0 ? s.revenue / s.total : 0
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.2))
                    Capsule().fill(Color(hex: 0x4ADE80)).frame(width: geo.size.width * progress)
                }
            }
            .frame(height: 8).padding(.top, 6)
            Text("\(formatBRL(s.revenue)) de \(formatBRL(s.total)) agendados no mês")
                .font(.system(size: 12.5)).foregroundColor(.white.opacity(0.85))
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Color(hex: 0x001969), Color(hex: 0x0B2E94)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 18))

        HStack(spacing: 12) {
            stat(isCurrentOrFuture ? "A receber (em aberto)" : "Não concluído", formatBRL(s.openValue), icon: "hourglass", color: Brand.amber)
            stat("Ticket médio", formatBRL(s.averageTicket), icon: "tag.fill", color: Brand.blue,
                 change: percentChange(s.averageTicket, report.previous.averageTicket))
        }
        HStack(spacing: 12) {
            stat("Agendamentos", "\(s.count)", icon: "calendar", color: Brand.blue, sub: s.doneCount == 1 ? "1 concluído" : "\(s.doneCount) concluídos")
            stat("Mês anterior", formatBRL(report.previous.revenue), icon: "clock.arrow.circlepath", color: Brand.muted, sub: "faturado")
        }

        section("Por vendedor", rows: report.bySeller, icon: "person.fill")
        section("Serviços mais feitos (top 10)", rows: report.byService, icon: "wrench.and.screwdriver.fill")

        Text("Considera a data do serviço. \"Faturado\" soma só os serviços marcados como realizados.")
            .font(.system(size: 12)).foregroundColor(Brand.muted)
    }

    private func changeLabel(_ change: Int, onDark: Bool = false) -> some View {
        let up = change > 0, down = change < 0
        let color: Color = onDark ? (up ? Color(hex: 0x86EFAC) : down ? Color(hex: 0xFCA5A5) : .white.opacity(0.8))
            : (up ? Brand.green : down ? Brand.danger : Brand.muted)
        return Label("\(abs(change))% vs. mês anterior", systemImage: up ? "arrow.up.right" : down ? "arrow.down.right" : "equal")
            .font(.system(size: 12, weight: .semibold)).foregroundColor(color)
    }

    private func stat(_ label: String, _ value: String, icon: String, color: Color, sub: String? = nil, change: Int? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundColor(color)
                Text(label).font(.system(size: 11.5)).foregroundColor(Brand.muted).lineLimit(1).minimumScaleFactor(0.8)
            }
            Text(value).font(.system(size: 18, weight: .bold)).foregroundColor(Brand.ink).lineLimit(1).minimumScaleFactor(0.6)
            if let sub { Text(sub).font(.system(size: 11.5)).foregroundColor(Brand.muted) }
            if let change { changeLabel(change) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func section(_ title: String, rows: [GroupRow], icon: String) -> some View {
        let maxValue = rows.map(\.summary.total).max() ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 15, weight: .bold)).foregroundColor(Brand.ink).padding(.top, 4)
            VStack(spacing: 0) {
                if rows.isEmpty {
                    Text("Nada neste mês.").font(.system(size: 14)).foregroundColor(Brand.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
                }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { Divider().overlay(Brand.line) }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top) {
                            Image(systemName: icon).font(.system(size: 11)).foregroundColor(Brand.muted).frame(width: 16).padding(.top, 3)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.label).font(.system(size: 14, weight: .semibold)).foregroundColor(Brand.ink).lineLimit(2)
                                Text("\(row.summary.count) ag. · \(row.summary.doneCount) concluídos").font(.system(size: 12)).foregroundColor(Brand.muted)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(formatBRL(row.summary.revenue)).font(.system(size: 14, weight: .semibold)).foregroundColor(Brand.green)
                                Text("total \(formatBRL(row.summary.total))").font(.system(size: 11.5)).foregroundColor(Brand.muted)
                            }
                        }
                        if maxValue > 0 {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Brand.blueSoft)
                                    Capsule().fill(Brand.blue.opacity(0.75)).frame(width: geo.size.width * row.summary.total / maxValue)
                                }
                            }
                            .frame(height: 5)
                            .padding(.leading, 24)
                        }
                    }
                    .padding(.vertical, 10)
                }
            }
            .padding(.horizontal, 14)
            .card()
        }
    }
}
