import SwiftUI
import TuckCore

private let cellBlue = Color.accentColor
private let cellIdle = Color.primary.opacity(0.16)
private let dotIdle = Color.primary.opacity(0.28)

struct LayoutGlyph: View {
    var placement: Placement

    var body: some View {
        let picture = LayoutPicture.make(for: placement)
        ZStack {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .stroke(Color.primary.opacity(0.35), lineWidth: 1)
            switch picture.kind {
            case .cells, .center:
                GeometryReader { geo in
                    let rect = picture.activeRect
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(cellBlue)
                        .frame(
                            width: max(2, geo.size.width * rect.width - 2),
                            height: max(2, geo.size.height * rect.height - 2)
                        )
                        .position(x: geo.size.width * rect.midX, y: geo.size.height * rect.midY)
                }
                .padding(1.5)
            case .nextDisplay:
                displayPair(filledOnRight: true)
            case .previousDisplay:
                displayPair(filledOnRight: false)
            case .restore:
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(cellBlue)
            }
        }
    }

    private func displayPair(filledOnRight: Bool) -> some View {
        HStack(spacing: 1) {
            miniScreen(filled: !filledOnRight)
            Image(systemName: filledOnRight ? "chevron.right" : "chevron.left")
                .font(.system(size: 5, weight: .bold))
                .foregroundStyle(cellBlue)
            miniScreen(filled: filledOnRight)
        }
        .padding(1)
    }

    private func miniScreen(filled: Bool) -> some View {
        RoundedRectangle(cornerRadius: 1, style: .continuous)
            .fill(filled ? cellBlue : Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .stroke(cellBlue, lineWidth: 1)
            )
    }
}

struct CellGridView: View {
    var picture: LayoutPicture

    var body: some View {
        ZStack {
            Canvas { context, size in
                let columns = LayoutPicture.columns
                let rows = LayoutPicture.rows
                let gap: CGFloat = 3
                let side = max(0, min((size.width - CGFloat(columns - 1) * gap) / CGFloat(columns),
                                      (size.height - CGFloat(rows - 1) * gap) / CGFloat(rows)))
                let pitch = side + gap
                let origin = CGPoint(x: (size.width - CGFloat(columns) * pitch + gap) / 2,
                                     y: (size.height - CGFloat(rows) * pitch + gap) / 2)
                var active = Path()
                var inactive = Path()
                for row in 0..<rows {
                    for column in 0..<columns {
                        let cell = CGRect(x: origin.x + CGFloat(column) * pitch,
                                          y: origin.y + CGFloat(row) * pitch,
                                          width: side, height: side)
                        let path = RoundedRectangle(cornerRadius: 3).path(in: cell)
                        if picture.isActive(column: column, row: row) {
                            active.addPath(path)
                        } else {
                            inactive.addPath(path)
                        }
                    }
                }
                context.fill(inactive, with: .color(cellIdle))
                context.fill(active, with: .color(cellBlue))
            }
            .accessibilityHidden(true)
            GeometryReader { geo in
                let rect = picture.activeRect
                if let label = picture.widthLabel {
                    fractionBadge(label)
                        .position(x: geo.size.width * rect.minX, y: geo.size.height * rect.midY)
                }
                if let label = picture.heightLabel {
                    fractionBadge(label)
                        .position(x: geo.size.width * rect.midX, y: geo.size.height * rect.minY)
                }
            }
        }
        .padding(16)
    }

    private func fractionBadge(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(cellBlue, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

struct ActivationMapView: View {
    var dots: ActivationDots

    var body: some View {
        Canvas { context, size in
            let columns = ActivationDots.columns
            let rows = ActivationDots.rows
            var zones = Path()
            for run in edgeRuns(dots) {
                let start = point(run.startColumn, run.startRow, in: size, columns: columns, rows: rows)
                let end = point(run.endColumn, run.endRow, in: size, columns: columns, rows: rows)
                let rect = CGRect(x: min(start.x, end.x) - 7, y: min(start.y, end.y) - 7,
                                  width: abs(end.x - start.x) + 14, height: abs(end.y - start.y) + 14)
                zones.addPath(RoundedRectangle(cornerRadius: 8).path(in: rect))
            }
            var active = Path()
            var inactive = Path()
            for row in 0..<rows {
                for column in 0..<columns {
                    let on = dots.isActive(column: column, row: row)
                    let center = point(column, row, in: size, columns: columns, rows: rows)
                    let radius: CGFloat = on ? 3.5 : 2.1
                    let rect = CGRect(x: center.x - radius, y: center.y - radius,
                                      width: radius * 2, height: radius * 2)
                    if on { active.addEllipse(in: rect) } else { inactive.addEllipse(in: rect) }
                }
            }
            context.fill(zones, with: .color(cellBlue))
            context.fill(inactive, with: .color(dotIdle))
            context.fill(active, with: .color(.white))
        }
        .padding(7)
        .aspectRatio(1.85, contentMode: .fit)
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .accessibilityHidden(true)
    }

    private func point(_ column: Int, _ row: Int, in size: CGSize, columns: Int, rows: Int) -> CGPoint {
        CGPoint(
            x: size.width * CGFloat(column) / CGFloat(columns - 1),
            y: size.height * CGFloat(row) / CGFloat(rows - 1)
        )
    }
}

private struct EdgeRun: Hashable {
    var startColumn: Int
    var startRow: Int
    var endColumn: Int
    var endRow: Int
}

private func edgeRuns(_ dots: ActivationDots) -> [EdgeRun] {
    var runs: [EdgeRun] = []
    func appendRun(columns: [Int], row: Int) {
        guard let first = columns.first, let last = columns.last else { return }
        runs.append(EdgeRun(startColumn: first, startRow: row, endColumn: last, endRow: row))
    }
    func appendVertical(rows: [Int], column: Int) {
        guard let first = rows.first, let last = rows.last else { return }
        runs.append(EdgeRun(startColumn: column, startRow: first, endColumn: column, endRow: last))
    }
    for row in [0, ActivationDots.rows - 1] {
        var streak: [Int] = []
        for column in 0..<ActivationDots.columns {
            if dots.isActive(column: column, row: row) {
                streak.append(column)
            } else if !streak.isEmpty {
                appendRun(columns: streak, row: row)
                streak = []
            }
        }
        if !streak.isEmpty { appendRun(columns: streak, row: row) }
    }
    for column in [0, ActivationDots.columns - 1] {
        var streak: [Int] = []
        for row in 1..<(ActivationDots.rows - 1) {
            if dots.isActive(column: column, row: row) {
                streak.append(row)
            } else if !streak.isEmpty {
                appendVertical(rows: streak, column: column)
                streak = []
            }
        }
        if !streak.isEmpty { appendVertical(rows: streak, column: column) }
    }
    return runs
}

struct CommandStudio: View {
    @ObservedObject var model: AppModel
    @Binding var recording: String?
    @State private var selectedID = "left"

    private var selected: Command {
        Catalog.command(id: selectedID) ?? Catalog.all[0]
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            commandList
            ScrollView { detail }
                .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var commandList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Catalog.groups, id: \.name) { group in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                        ForEach(group.commands) { command in
                            commandButton(command)
                        }
                    }
                }
            }
            .padding(8)
        }
        .frame(width: 210)
        .frame(maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(selected.title)
                .font(.title3.weight(.semibold))
            previewCard
            shortcutCard
            activationCard
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func commandButton(_ command: Command) -> some View {
        let on = command.id == selected.id
        return Button {
            selectedID = command.id
        } label: {
            HStack(spacing: 8) {
                LayoutGlyph(placement: command.placement)
                    .frame(width: 22, height: 16)
                Text(command.title)
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .foregroundStyle(on ? Color.white : Color.primary)
            .background(on ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var previewCard: some View {
        panel {
            Text("Intended window size and position")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            preview
                .frame(maxWidth: .infinity)
                .frame(height: 136)
        }
    }

    @ViewBuilder
    private var preview: some View {
        let picture = LayoutPicture.make(for: selected.placement)
        switch picture.kind {
        case .cells:
            CellGridView(picture: picture)
        case .center:
            centerArt
        case .nextDisplay:
            displayArt(forward: true)
        case .previousDisplay:
            displayArt(forward: false)
        case .restore:
            restoreArt
        }
    }

    private var centerArt: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(cellIdle, lineWidth: 8)
                .padding(24)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(cellBlue)
                .frame(width: 72, height: 48)
        }
    }

    private func displayArt(forward: Bool) -> some View {
        HStack(spacing: 16) {
            screenBlock(filled: !forward)
            Image(systemName: forward ? "arrow.right" : "arrow.left")
                .font(.title3.weight(.semibold))
                .foregroundStyle(cellBlue)
            screenBlock(filled: forward)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func screenBlock(filled: Bool) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(filled ? cellBlue : cellIdle)
            .frame(width: 88, height: 58)
    }

    private var restoreArt: some View {
        HStack(spacing: 14) {
            Image(systemName: "arrow.uturn.backward")
                .font(.title2.weight(.semibold))
                .foregroundStyle(cellBlue)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(cellBlue, lineWidth: 3)
                .frame(width: 88, height: 58)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var shortcutCard: some View {
        panel {
            HStack {
                Text("Keyboard shortcut")
                Spacer()
                Button(recording == selected.id ? "Cancel" : "Record") {
                    recording = recording == selected.id ? nil : selected.id
                    model.shortcutMessage = nil
                }
                .buttonStyle(.borderless)
            }
            HStack {
                Spacer()
                Text(shortcutText)
                    .font(.body.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.06), in: Capsule())
            if model.settings.shortcut(for: selected) != nil,
               let alternate = Catalog.repeatedShortcut(for: selected) {
                Text("Press twice for \(alternate.placement == .maximize ? "Fill Screen" : alternate.title).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let message = model.shortcutMessage, recording == nil {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var shortcutText: String {
        if recording == selected.id { return "Type a shortcut" }
        if let shortcut = model.settings.shortcut(for: selected) {
            return Keys.shortcutText(shortcut)
        }
        return "None"
    }

    private var activationCard: some View {
        let zone = Catalog.dragZone(for: selected)
        let dots = ActivationDots.make(
            zone: zone,
            edge: CGFloat(model.settings.edgeWidth),
            corner: CGFloat(model.settings.cornerLength)
        )
        return panel {
            Text("Activation area for dragging")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            ActivationMapView(dots: dots)
                .frame(height: 120)
            if zone == nil {
                Text("Shortcut only. Dragging does not trigger this command.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func panel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}
