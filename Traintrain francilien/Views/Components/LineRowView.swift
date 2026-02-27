import SwiftUI

struct LineRowView: View {
    let line: Line

    var body: some View {
        HStack(spacing: 12) {
            Text(line.shortName)
                .font(.subheadline)
                .fontWeight(.bold)
                .foregroundStyle(Color(hex: line.textColorHex))
                .frame(width: 40, height: 40)
                .background(Color(hex: line.colorHex))
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(line.name)
                    .font(.body)
                Label(line.mode.displayName, systemImage: line.mode.systemImage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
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
    return LineRowView(line: line)
}
