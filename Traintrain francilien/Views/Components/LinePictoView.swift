import SwiftUI
import UIKit

/// Affiche le picto officiel de transit si disponible, sinon le badge colore classique.
///
/// Les assets sont nommes `transit_metro_1`, `transit_rer_a`, etc.
/// Le format est : `transit_[mode]_[shortName]` en minuscules.
struct LinePictoView: View {
    let line: Line
    var size: CGFloat = 44

    private var assetName: String {
        "transit_\(line.mode.rawValue)_\(line.shortName.lowercased())"
    }

    var body: some View {
        if UIImage(named: assetName) != nil {
            Image(assetName)
                .resizable()
                .scaledToFit()
                .frame(height: size)
                .accessibilityLabel("Ligne \(line.shortName)")
        } else {
            Text(line.shortName)
                .font(.headline)
                .fontWeight(.bold)
                .foregroundStyle(Color(hex: line.textColorHex))
                .frame(width: size, height: size)
                .background(Color(hex: line.colorHex))
                .clipShape(RoundedRectangle(cornerRadius: size * 0.23))
                .accessibilityLabel("Ligne \(line.shortName)")
        }
    }
}
