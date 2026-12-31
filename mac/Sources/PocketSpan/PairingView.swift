import CoreImage.CIFilterBuiltins
import PocketSpanCore
import SwiftUI

struct PairingView: View {
    let offer: PairingOffer

    var body: some View {
        VStack(spacing: 8) {
            if let img = Self.qr(offer.uri) {
                Image(nsImage: img).interpolation(.none).resizable().scaledToFit()
                    .padding(10).background(.white).clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel("QR code for pairing")
            }
            Text("In PocketSpan on your phone, tap “Scan code”")
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 4) {
                Text("The code is valid for")
                Text(timerInterval: Date()...max(Date(), offer.expires), countsDown: true).monospacedDigit()
            }
            .font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    static func qr(_ s: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(s.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage, let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return NSImage(cgImage: cg, size: out.extent.size)
    }
}
