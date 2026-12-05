import SwiftUI

/// Modo de ver a agenda.
enum AgendaMode: String, CaseIterable, Identifiable {
    case list = "Lista", day = "Dia", month = "Mês"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .list: return "list.bullet"
        case .day: return "calendar.day.timeline.left"
        case .month: return "calendar"
        }
    }
}

/// Horário de funcionamento da grade (cresce se houver agendamento fora dele).
private let openHour = 7
private let closeHour = 19
private let hourHeight: CGFloat = 64
private let timeColumn: CGFloat = 46

private var mondayCalendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.locale = ptBR
    c.firstWeekday = 2
    return c
}

private func startOfWeek(_ date: Date) -> Date {
    let c = mondayCalendar
    return c.dateInterval(of: .weekOfYear, for: date)?.start ?? c.startOfDay(for: date)
}

private func addDays(_ date: Date, _ days: Int) -> Date {
    Calendar.current.date(byAdding: .day, value: days, to: date) ?? date
}

/// Cores do evento: concluído (verde), atrasado (vermelho), horário passou (laranja), normal (azul).
private func eventColors(_ a: Appointment, todayIso: String, nowMinutes: Int) -> (bg: Color, fg: Color) {
    if a.isCompleted { return (Brand.greenSoft, Brand.green) }
    if a.date < todayIso { return (Brand.dangerSoft, Brand.danger) }
    if a.date == todayIso, let m = timeToMinutes(a.time), m <= nowMinutes { return (Brand.amberSoft, Brand.amber) }
    return (Brand.blueSoft, Brand.blue)
}

struct Placed: Identifiable {
    var id: String { item.id }
    let item: Appointment
    let start: Int
    let lane: Int
    var lanes: Int
}

/// Distribui os agendamentos de um dia em faixas lado a lado quando os horários se encostam (igual ao site).
func layoutDay(_ items: [Appointment]) -> [Placed] {
    let sorted = items.compactMap { a in timeToMinutes(a.time).map { (a, $0) } }.sorted { $0.1 < $1.1 }
    var result: [Placed] = []
    var cluster: [(Appointment, Int)] = []
    var clusterEnd = Int.min

    func flush() {
        var laneEnds: [Int] = []
        var placed: [Placed] = []
        for (item, start) in cluster {
            var lane = laneEnds.firstIndex { $0 <= start } ?? -1
            if lane == -1 { lane = laneEnds.count; laneEnds.append(0) }
            laneEnds[lane] = start + windowMinutes
            placed.append(Placed(item: item, start: start, lane: lane, lanes: 0))
        }
        result += placed.map { var p = $0; p.lanes = laneEnds.count; return p }
        cluster = []
    }

    for each in sorted {
        if each.1 >= clusterEnd { flush() }
        cluster.append(each)
        clusterEnd = max(clusterEnd, each.1 + windowMinutes)
    }
    flush()
    return result
}

/// Agenda em forma de calendário: "Dia" (linha do tempo com a semana em cima) e "Mês".
struct CalendarPanel: View {
    let mode: AgendaMode
    @ObservedObject var store: AgendaStore
    let now: Date
    let canCreate: Bool
    @Binding var selectedDay: Date
    let onPickSlot: (String, String) -> Void
    let onSelect: (Appointment) -> Void
    let onShowDay: () -> Void

    @State private var monthAnchor = Date()
    @State private var older: [Appointment] = []
    @State private var olderRange = ""

    private var todayIso: String { isoDay(now) }
    private var nowMinutes: Int { timeToMinutes(hhmm(now)) ?? 0 }
    private var loadedFrom: String {
        isoDay(Calendar.current.date(byAdding: .day, value: -AgendaStore.recentDays, to: Date()) ?? Date())
    }

    private var all: [Appointment] {
        var byId: [String: Appointment] = [:]
        for a in older + store.appointments where !a.isDeleted { byId[a.id] = a }
        return Array(byId.values)
    }

    private func items(on iso: String) -> [Appointment] {
        all.filter { $0.date == iso }.sorted { $0.time < $1.time }
    }

    var body: some View {
        Group {
            if mode == .month { monthView } else { dayView }
        }
        .task(id: rangeKey) { await loadOlder() }
    }

    // MARK: Dados antigos

    private var visibleRange: (String, String) {
        if mode == .month {
            let first = mondayCalendar.dateInterval(of: .month, for: monthAnchor)?.start ?? monthAnchor
            let start = startOfWeek(first)
            return (isoDay(start), isoDay(addDays(start, 41)))
        }
        let start = startOfWeek(selectedDay)
        return (isoDay(start), isoDay(addDays(start, 6)))
    }

    private var rangeKey: String { "\(visibleRange.0)|\(visibleRange.1)" }

    /// A agenda ao vivo só tem os últimos dias. Se o calendário mostrar datas mais antigas, busca esse pedaço.
    private func loadOlder() async {
        let (start, end) = visibleRange
        guard start < loadedFrom else { older = []; return }
        let olderEnd = end < loadedFrom ? end : isoDay(addDays(parseISO(loadedFrom) ?? Date(), -1))
        older = (try? await Repository.fetchBetween(unitId: store.unitId, start: start, end: olderEnd)) ?? []
    }

    // MARK: Dia

    private var dayView: some View {
        let iso = isoDay(selectedDay)
        let list = items(on: iso)
        let placed = layoutDay(list)
        let noTime = list.filter { timeToMinutes($0.time) == nil }
        let firstHour = min(openHour, (placed.map(\.start).min() ?? openHour * 60) / 60)
        let lastHour = max(closeHour, ((placed.map(\.start).max() ?? 0) + windowMinutes + 59) / 60)

        return VStack(alignment: .leading, spacing: 12) {
            weekStrip
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(formatDate(selectedDay, "EEEE, dd 'de' MMMM").capitalizedFirst)
                        .font(.system(size: 16, weight: .bold)).foregroundColor(Brand.ink)
                    Text(list.isEmpty ? "Dia livre" : list.count == 1 ? "1 agendamento" : "\(list.count) agendamentos")
                        .font(.system(size: 12.5)).foregroundColor(Brand.muted)
                }
                Spacer()
                if canCreate {
                    Text("Toque num horário livre para agendar").font(.system(size: 11)).foregroundColor(Brand.muted)
                        .multilineTextAlignment(.trailing).frame(maxWidth: 130, alignment: .trailing)
                }
            }

            ForEach(noTime) { a in
                eventBlock(a, compact: false).frame(height: 52).onTapGesture { onSelect(a) }
            }

            timeline(iso: iso, placed: placed, firstHour: firstHour, lastHour: lastHour)
        }
        .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { value in
            if abs(value.translation.width) > abs(value.translation.height) * 1.5 {
                withAnimation { selectedDay = addDays(selectedDay, value.translation.width < 0 ? 1 : -1) }
            }
        })
    }

    private var weekStrip: some View {
        let start = startOfWeek(selectedDay)
        return VStack(spacing: 10) {
            HStack {
                Button { withAnimation { selectedDay = addDays(selectedDay, -7) } } label: {
                    Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).frame(width: 36, height: 36)
                }
                Spacer()
                Text(weekTitle(start)).font(.system(size: 14, weight: .semibold)).foregroundColor(Brand.ink)
                Spacer()
                if isoDay(selectedDay) != todayIso {
                    Button("Hoje") { withAnimation { selectedDay = Date() } }
                        .font(.system(size: 13, weight: .semibold))
                }
                Button { withAnimation { selectedDay = addDays(selectedDay, 7) } } label: {
                    Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold)).frame(width: 36, height: 36)
                }
            }
            .foregroundColor(Brand.blue)

            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { offset in
                    let day = addDays(start, offset)
                    dayChip(day)
                }
            }
        }
        .padding(10)
        .card()
    }

    private func weekTitle(_ start: Date) -> String {
        let end = addDays(start, 6)
        let sameMonth = Calendar.current.component(.month, from: start) == Calendar.current.component(.month, from: end)
        return "\(formatDate(start, sameMonth ? "d" : "d MMM")) – \(formatDate(end, "d 'de' MMM"))"
    }

    private func dayChip(_ day: Date) -> some View {
        let iso = isoDay(day)
        let on = iso == isoDay(selectedDay)
        let isToday = iso == todayIso
        let count = items(on: iso).count
        return Button { withAnimation(.easeInOut(duration: 0.15)) { selectedDay = day } } label: {
            VStack(spacing: 4) {
                Text(formatDate(day, "EEEEE").uppercased()).font(.system(size: 11, weight: .semibold))
                    .foregroundColor(on ? .white.opacity(0.85) : Brand.muted)
                Text(formatDate(day, "d")).font(.system(size: 17, weight: on || isToday ? .bold : .medium))
                    .foregroundColor(on ? .white : isToday ? Brand.blue : Brand.ink)
                Text(count > 0 ? "\(count)" : " ")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(on ? Brand.blue : .white)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(count > 0 ? (on ? Color.white : Brand.blue) : Color.clear)
                    .clipShape(Capsule())
            }
            .frame(maxWidth: .infinity).padding(.vertical, 8)
            .background(on ? Brand.blue : isToday ? Brand.blueSoft : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private func timeline(iso: String, placed: [Placed], firstHour: Int, lastHour: Int) -> some View {
        let hours = Array(firstHour..<lastHour)
        let height = CGFloat(hours.count) * hourHeight
        let isToday = iso == todayIso
        let past = iso < todayIso

        return GeometryReader { geo in
            let width = geo.size.width - timeColumn - 8
            ZStack(alignment: .topLeading) {
                // Linhas das horas + espaços livres (meia em meia hora).
                ForEach(hours, id: \.self) { h in
                    let y = CGFloat(h - firstHour) * hourHeight
                    Text(String(format: "%02d:00", h)).font(.system(size: 11, weight: .medium)).foregroundColor(Brand.muted)
                        .frame(width: timeColumn - 6, alignment: .trailing)
                        .offset(y: y - 7)
                    Rectangle().fill(Brand.line).frame(width: width + 8, height: 1).offset(x: timeColumn, y: y)
                    Rectangle().fill(Brand.line.opacity(0.5)).frame(width: width + 8, height: 1).offset(x: timeColumn, y: y + hourHeight / 2)
                    if canCreate && !past {
                        ForEach([0, 30], id: \.self) { m in
                            let slot = String(format: "%02d:%02d", h, m)
                            let slotPast = isToday && h * 60 + m < nowMinutes
                            Button { onPickSlot(iso, slot) } label: {
                                Color.clear.contentShape(Rectangle())
                            }
                            .buttonStyle(FreeSlotStyle(label: slot))
                            .frame(width: width, height: hourHeight / 2)
                            .offset(x: timeColumn + 4, y: y + CGFloat(m) / 60 * hourHeight)
                            .disabled(slotPast)
                        }
                    }
                }

                // Agendamentos.
                ForEach(placed) { p in
                    let laneWidth = width / CGFloat(max(p.lanes, 1))
                    eventBlock(p.item, compact: p.lanes > 1)
                        .frame(width: laneWidth - 3, height: CGFloat(windowMinutes) / 60 * hourHeight - 3)
                        .offset(x: timeColumn + 4 + CGFloat(p.lane) * laneWidth,
                                y: CGFloat(p.start - firstHour * 60) / 60 * hourHeight + 1)
                        .onTapGesture { onSelect(p.item) }
                }

                // Linha de "agora".
                if isToday && nowMinutes >= firstHour * 60 && nowMinutes <= lastHour * 60 {
                    let y = CGFloat(nowMinutes - firstHour * 60) / 60 * hourHeight
                    HStack(spacing: 0) {
                        Circle().fill(Brand.danger).frame(width: 9, height: 9)
                        Rectangle().fill(Brand.danger).frame(height: 2)
                    }
                    .frame(width: width + 8)
                    .offset(x: timeColumn - 4, y: y - 4.5)
                    .allowsHitTesting(false)
                }
            }
        }
        .frame(height: height + 8)
        .padding(.vertical, 10).padding(.trailing, 8)
        .card()
    }

    private func eventBlock(_ a: Appointment, compact: Bool) -> some View {
        let colors = eventColors(a, todayIso: todayIso, nowMinutes: nowMinutes)
        return HStack(spacing: 0) {
            Rectangle().fill(colors.fg).frame(width: 4)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(a.time.isEmpty ? "Sem horário" : a.time).font(.system(size: 11, weight: .bold)).foregroundColor(colors.fg)
                    if a.isCompleted { Image(systemName: "checkmark.circle.fill").font(.system(size: 10)).foregroundColor(colors.fg) }
                    if isClientConfirmed(a) && !a.isCompleted { Image(systemName: "hand.thumbsup.fill").font(.system(size: 10)).foregroundColor(Brand.whats) }
                    if a.isStarred { Image(systemName: "star.fill").font(.system(size: 9)).foregroundColor(Color(hex: 0xFBBF24)) }
                }
                Text(a.client.isEmpty ? "Sem nome" : a.client).font(.system(size: 13, weight: .semibold)).foregroundColor(Brand.ink).lineLimit(1)
                if !compact {
                    Text([a.car, a.service].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 11.5)).foregroundColor(Brand.text).lineLimit(1)
                }
            }
            .padding(.horizontal, 7).padding(.vertical, 5)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(colors.bg)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    // MARK: Mês

    private var monthView: some View {
        let monthStart = mondayCalendar.dateInterval(of: .month, for: monthAnchor)?.start ?? monthAnchor
        let gridStart = startOfWeek(monthStart)
        let month = Calendar.current.component(.month, from: monthStart)
        let monthIso = String(isoDay(monthStart).prefix(7))
        let monthItems = all.filter { $0.date.hasPrefix(monthIso) }
        let total = monthItems.reduce(0) { $0 + $1.priceCents }

        return VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 10) {
                HStack {
                    Button { withAnimation { monthAnchor = Calendar.current.date(byAdding: .month, value: -1, to: monthAnchor) ?? monthAnchor } } label: {
                        Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).frame(width: 36, height: 36)
                    }
                    Spacer()
                    Text(formatDate(monthStart, "MMMM 'de' yyyy").capitalizedFirst).font(.system(size: 16, weight: .bold)).foregroundColor(Brand.ink)
                    Spacer()
                    Button { withAnimation { monthAnchor = Calendar.current.date(byAdding: .month, value: 1, to: monthAnchor) ?? monthAnchor } } label: {
                        Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold)).frame(width: 36, height: 36)
                    }
                }
                .foregroundColor(Brand.blue)

                HStack(spacing: 0) {
                    ForEach(["S", "T", "Q", "Q", "S", "S", "D"].indices, id: \.self) { i in
                        Text(["S", "T", "Q", "Q", "S", "S", "D"][i]).font(.system(size: 11, weight: .semibold)).foregroundColor(Brand.muted)
                            .frame(maxWidth: .infinity)
                    }
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                    ForEach(0..<42, id: \.self) { offset in
                        let day = addDays(gridStart, offset)
                        monthCell(day, inMonth: Calendar.current.component(.month, from: day) == month)
                    }
                }
            }
            .padding(10)
            .card()

            HStack(spacing: 10) {
                monthStat("Agendamentos", "\(monthItems.count)")
                monthStat("Concluídos", "\(monthItems.filter(\.isCompleted).count)")
                monthStat("Valor total", formatBRL(Double(total) / 100))
            }

            HStack(spacing: 14) {
                legend(Brand.blue, "Agendado")
                legend(Brand.green, "Concluído")
                legend(Brand.danger, "Atrasado")
            }
            .font(.system(size: 11.5)).foregroundColor(Brand.muted)
            .frame(maxWidth: .infinity)
        }
    }

    private func monthCell(_ day: Date, inMonth: Bool) -> some View {
        let iso = isoDay(day)
        let list = items(on: iso)
        let isToday = iso == todayIso
        return Button {
            selectedDay = day
            onShowDay()
        } label: {
            VStack(spacing: 4) {
                Text(formatDate(day, "d"))
                    .font(.system(size: 14, weight: isToday ? .bold : .medium))
                    .foregroundColor(isToday ? .white : inMonth ? Brand.ink : Brand.muted.opacity(0.5))
                    .frame(width: 28, height: 28)
                    .background(isToday ? Brand.blue : Color.clear)
                    .clipShape(Circle())
                HStack(spacing: 2) {
                    ForEach(list.prefix(3)) { a in
                        Circle().fill(eventColors(a, todayIso: todayIso, nowMinutes: nowMinutes).fg).frame(width: 5, height: 5)
                    }
                }
                .frame(height: 5)
                Text(list.isEmpty ? " " : "\(list.count)")
                    .font(.system(size: 10, weight: .semibold)).foregroundColor(Brand.muted)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 5)
            .background(list.isEmpty || !inMonth ? Color.clear : Brand.tint)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .opacity(inMonth ? 1 : 0.55)
        }
        .buttonStyle(.plain)
    }

    private func monthStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 11.5)).foregroundColor(Brand.muted)
            Text(value).font(.system(size: 16, weight: .bold)).foregroundColor(Brand.ink).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) { Circle().fill(color).frame(width: 7, height: 7); Text(text) }
    }
}

/// Espaço livre na grade: aparece um "+ 09:30" leve ao tocar.
private struct FreeSlotStyle: ButtonStyle {
    let label: String
    func makeBody(configuration: Configuration) -> some View {
        ZStack(alignment: .leading) {
            configuration.label
            if configuration.isPressed {
                RoundedRectangle(cornerRadius: 8).fill(Brand.blueSoft)
                    .overlay(alignment: .leading) {
                        Text("+ \(label)").font(.system(size: 12, weight: .semibold)).foregroundColor(Brand.blue).padding(.leading, 8)
                    }
            }
        }
    }
}
