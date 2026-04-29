import SwiftUI

struct LineRowView: View {
    let line: Line

    var body: some View {
        HStack(spacing: 12) {
            LinePictoView(line: line, size: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text(line.name)
                    .font(.body)
                Label(line.mode.displayName, systemImage: line.mode.systemImage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(line.name), \(line.mode.displayName)")
    }
}

#Preview {
    let line = Line(
        id: "1",
        name: "Métro Ligne 1",
        shortName: "1",
        colorHex: "#FFCC00",
        textColorHex: "#000000",
        mode: .metro,
        operatorName: "RATP"
    )
    LineRowView(line: line)
}
