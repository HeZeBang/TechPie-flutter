import SwiftUI
import WidgetKit
import ImageIO

private struct EcardPayEntry: TimelineEntry {
  let date: Date
}

private struct EcardPayProvider: TimelineProvider {
  func placeholder(in context: Context) -> EcardPayEntry {
    EcardPayEntry(date: Date())
  }

  func getSnapshot(
    in context: Context,
    completion: @escaping (EcardPayEntry) -> Void
  ) {
    completion(EcardPayEntry(date: Date()))
  }

  func getTimeline(
    in context: Context,
    completion: @escaping (Timeline<EcardPayEntry>) -> Void
  ) {
    completion(
      Timeline(
        entries: [EcardPayEntry(date: Date())],
        policy: .never
      )
    )
  }
}

private struct EcardPayWidgetView: View {
  private static let campusRed = Color(red: 148.0 / 255, green: 9.0 / 255, blue: 16.0 / 255)
  private static let campusRedLight = Color(red: 184.0 / 255, green: 21.0 / 255, blue: 32.0 / 255)
  private static let cardCanvas = Color(red: 254.0 / 255, green: 249.0 / 255, blue: 249.0 / 255)
  private static let titleInk = Color(red: 29.0 / 255, green: 29.0 / 255, blue: 31.0 / 255)
  private static let subtitleInk = Color(red: 110.0 / 255, green: 110.0 / 255, blue: 115.0 / 255)

  var body: some View {
    Group {
      if #available(iOS 17.0, *) {
        content.containerBackground(for: .widget) { artwork }
      } else {
        content.padding(16).background(artwork)
      }
    }
    .widgetURL(URL(string: "techpie://ecard/pay"))
  }

  @ViewBuilder
  private var artwork: some View {
    ZStack {
      Self.cardCanvas
      if let url = Bundle.main.url(forResource: "widget-background", withExtension: "png"),
         let source = CGImageSourceCreateWithURL(url as CFURL, nil),
         let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
           kCGImageSourceCreateThumbnailFromImageAlways: true,
           kCGImageSourceThumbnailMaxPixelSize: 512,
           kCGImageSourceShouldCacheImmediately: true,
         ] as CFDictionary) {
        // WidgetKit archives the rendered image; bound its decoded memory cost.
        Image(decorative: image, scale: 1).resizable().scaledToFill()
      }
      LinearGradient(
        colors: [
          Self.campusRed.opacity(0.06),
          Self.cardCanvas.opacity(0.0),
          Self.cardCanvas.opacity(0.42),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
    }
  }

  private var content: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(alignment: .top) {
        ZStack {
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(
              LinearGradient(
                colors: [Self.campusRedLight, Self.campusRed],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              )
            )
            .overlay(
              RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.22), lineWidth: 0.75)
            )
            .frame(width: 44, height: 44)
            .shadow(color: Self.campusRed.opacity(0.22), radius: 8, x: 0, y: 4)
          Image(systemName: "qrcode")
            .font(.system(size: 22, weight: .semibold))
            .foregroundColor(.white)
        }
        .accessibilityHidden(true)
        Spacer(minLength: 4)
        Text("TechPie")
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundColor(Self.campusRed.opacity(0.45))
          .padding(.top, 2)
          .accessibilityHidden(true)
      }
      Spacer(minLength: 8)
      Text("widget.title")
        .font(.system(size: 18, weight: .bold))
        .foregroundColor(Self.titleInk)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
      Text("widget.subtitle")
        .font(.system(size: 11.5, weight: .medium))
        .foregroundColor(Self.subtitleInk)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}

struct EcardPayWidget: Widget {
  let kind = "EcardPayWidget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: EcardPayProvider()) { _ in
      EcardPayWidgetView()
    }
    .configurationDisplayName("widget.title")
    .description("widget.description")
    .supportedFamilies([.systemSmall])
  }
}

@main
struct TechPieWidgets: WidgetBundle {
  var body: some Widget {
    EcardPayWidget()
    DeadlineWidget()
  }
}
