import SwiftUI
import WidgetKit

struct DeadlineEntry: TimelineEntry {
  let date: Date
  let state: DeadlineSnapshotState
}

struct DeadlineProvider: TimelineProvider {
  func placeholder(in context: Context) -> DeadlineEntry {
    DeadlineEntry(date: Date(), state: .notSynced)
  }

  func getSnapshot(in context: Context, completion: @escaping (DeadlineEntry) -> Void) {
    let now = Date()
    completion(DeadlineEntry(date: now, state: read()))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<DeadlineEntry>) -> Void) {
    let now = Date()
    let state = read()
    let dates: [Date]
    if case .ready(let snapshot) = state { dates = snapshot.timelineDates(after: now) }
    else { dates = [now, now.addingTimeInterval(24 * 3600)] }
    completion(Timeline(entries: dates.map { DeadlineEntry(date: $0, state: state) }, policy: .atEnd))
  }

  private func read() -> DeadlineSnapshotState {
    DeadlineSnapshotStore.configured()?.read() ?? .unavailable
  }
}

#if os(macOS)
@main
#endif
struct DeadlineWidget: Widget {
  static let kind = "DeadlineWidget"
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: Self.kind, provider: DeadlineProvider()) { entry in
      DeadlineWidgetView(entry: entry)
    }
    .configurationDisplayName("deadline.widget.title")
    .description("deadline.widget.description")
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}

private enum DeadlineUrgency {
  case urgent
  case soon
  case normal
}

private struct AppleDeadlinePalette {
  let isDark: Bool

  // Apple system semantic colors + TechPie brand red anchor
  var brandRed: Color {
    isDark
      ? Color(red: 255.0 / 255, green: 69.0 / 255, blue: 58.0 / 255)
      : Color(red: 163.0 / 255, green: 11.0 / 255, blue: 25.0 / 255)
  }

  var urgentColor: Color {
    isDark
      ? Color(red: 255.0 / 255, green: 69.0 / 255, blue: 58.0 / 255)
      : Color(red: 255.0 / 255, green: 59.0 / 255, blue: 48.0 / 255)
  }

  var soonColor: Color {
    isDark
      ? Color(red: 255.0 / 255, green: 159.0 / 255, blue: 10.0 / 255)
      : Color(red: 255.0 / 255, green: 149.0 / 255, blue: 0.0 / 255)
  }

  var assignmentColor: Color {
    isDark
      ? Color(red: 10.0 / 255, green: 132.0 / 255, blue: 255.0 / 255)
      : Color(red: 0.0 / 255, green: 122.0 / 255, blue: 255.0 / 255)
  }

  var examColor: Color {
    isDark
      ? Color(red: 255.0 / 255, green: 159.0 / 255, blue: 10.0 / 255)
      : Color(red: 230.0 / 255, green: 118.0 / 255, blue: 0.0 / 255)
  }

  var separator: Color {
    isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.07)
  }

  func barColor(for item: DeadlineItem, urgency: DeadlineUrgency) -> Color {
    switch urgency {
    case .urgent: return urgentColor
    case .soon: return soonColor
    case .normal: return item.kind == .exam ? examColor : assignmentColor
    }
  }

  func highlightFill(for urgency: DeadlineUrgency) -> Color {
    switch urgency {
    case .urgent: return urgentColor.opacity(isDark ? 0.14 : 0.08)
    case .soon: return soonColor.opacity(isDark ? 0.11 : 0.06)
    case .normal: return Color.clear
    }
  }

  func pillFill(for urgency: DeadlineUrgency) -> Color {
    switch urgency {
    case .urgent: return urgentColor.opacity(isDark ? 0.22 : 0.12)
    case .soon: return soonColor.opacity(isDark ? 0.20 : 0.12)
    case .normal: return Color.clear
    }
  }

  func timeColor(for urgency: DeadlineUrgency) -> Color {
    switch urgency {
    case .urgent: return urgentColor
    case .soon: return soonColor
    case .normal: return .secondary
    }
  }
}

struct DeadlineWidgetView: View {
  let entry: DeadlineEntry
  @Environment(\.widgetFamily) private var family
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.locale) private var locale
  @Environment(\.calendar) private var calendar

  private var palette: AppleDeadlinePalette {
    AppleDeadlinePalette(isDark: colorScheme == .dark)
  }

  private var limit: Int {
    switch family {
    case .systemSmall: return 2
    case .systemMedium: return 3
    default: return 6
    }
  }

  private var upcomingCount: Int {
    guard case .ready(let snapshot) = entry.state else { return 0 }
    return snapshot.upcoming(at: entry.date, limit: 99).count
  }

  var body: some View {
    Group {
      if #available(iOS 17.0, macOS 14.0, *) {
        content.containerBackground(for: .widget) { Color.widgetBackground }
      } else {
        content.padding(16).background(Color.widgetBackground)
      }
    }
    .widgetURL(URL(string: "techpie://deadlines"))
  }

  private var content: some View {
    VStack(alignment: .leading, spacing: family == .systemSmall ? 8 : 6) {
      header
      switch entry.state {
      case .notSynced:
        message("deadline.widget.notSynced", icon: "arrow.triangle.2.circlepath", tint: palette.brandRed)
      case .unavailable:
        message("deadline.widget.unavailable", icon: "exclamationmark.circle", tint: palette.soonColor)
      case .ready(let snapshot):
        let items = snapshot.upcoming(at: entry.date, limit: limit)
        if items.isEmpty {
          message("deadline.widget.empty", icon: "checkmark.circle.fill", tint: .green)
        } else if items.count == 1 {
          single(items[0])
        } else {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
              let level = urgency(for: item)
              let prevUrgent = index > 0 && urgency(for: items[index - 1]) == .urgent
              if index > 0 && level != .urgent && !prevUrgent {
                Rectangle()
                  .fill(palette.separator)
                  .frame(height: 0.5)
                  .padding(.leading, 11)
                  .padding(.vertical, family == .systemSmall ? 6 : 2)
              } else if index > 0 {
                Spacer().frame(height: family == .systemSmall ? 6 : 3)
              }
              if family == .systemSmall {
                compactRow(item, level: level)
              } else {
                listRow(item, level: level, spacious: family == .systemLarge && items.count <= 4)
              }
            }
          }
          .frame(maxHeight: .infinity, alignment: .top)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private var header: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Text("deadline.widget.title")
        .font(.system(size: family == .systemSmall ? 13 : 14, weight: .bold))
        .foregroundColor(palette.brandRed)
        .accentable()
      Spacer(minLength: 4)
      if upcomingCount > 0 {
        Text("\(upcomingCount)")
          .font(.system(size: family == .systemSmall ? 16 : 18, weight: .bold, design: .rounded))
          .monospacedDigit()
          .foregroundColor(.primary)
          .accentable()
      } else {
        Text("TechPie")
          .font(.system(size: 11, weight: .medium))
          .foregroundColor(.secondary)
      }
    }
  }

  private func message(_ text: LocalizedStringKey, icon: String, tint: Color) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Spacer(minLength: 0)
      Image(systemName: icon)
        .font(.system(size: 24, weight: .medium))
        .foregroundColor(tint)
        .accentable()
        .accessibilityHidden(true)
      Text(text)
        .font(.system(size: 13, weight: .medium))
        .foregroundColor(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }

  private func urgency(for item: DeadlineItem) -> DeadlineUrgency {
    let seconds = item.due.timeIntervalSince(entry.date)
    if seconds <= 12 * 3600 { return .urgent }
    if seconds <= 36 * 3600 { return .soon }
    return .normal
  }

  private func label(_ item: DeadlineItem, compact: Bool) -> String {
    DeadlineDateLabel.string(for: item.due, at: entry.date, compact: compact, calendar: calendar, locale: locale)
  }

  private func accessibility(_ item: DeadlineItem) -> String {
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.timeZone = calendar.timeZone
    formatter.dateStyle = .long
    formatter.timeStyle = .short
    let remaining = DeadlineSnapshot.remainingHours(item, at: entry.date).map {
      "\(NSLocalizedString("deadline.widget.remaining", comment: "Remaining time")), \(remainingLabel($0))"
    } ?? ""
    return "\(item.title), \(item.course), \(item.kind.rawValue), \(formatter.string(from: item.due)), \(remaining)"
  }

  private func compactRow(_ item: DeadlineItem, level: DeadlineUrgency) -> some View {
    HStack(spacing: 8) {
      Capsule()
        .fill(palette.barColor(for: item, urgency: level))
        .frame(width: 3)
        .padding(.vertical, 2)
        .accentable()
      VStack(alignment: .leading, spacing: 2) {
        Text(item.title)
          .font(.system(size: 12.5, weight: .semibold))
          .foregroundColor(.primary)
          .lineLimit(1)
        HStack(spacing: 4) {
          Text(item.course)
            .font(.system(size: 11))
            .foregroundColor(.secondary)
            .lineLimit(1)
          Spacer(minLength: 4)
          if let hours = DeadlineSnapshot.remainingHours(item, at: entry.date) {
            Text(remainingLabel(hours))
              .font(.system(size: 11, weight: level == .normal ? .medium : .semibold, design: .rounded))
              .monospacedDigit()
              .foregroundColor(palette.timeColor(for: level))
              .lineLimit(1)
              .fixedSize(horizontal: true, vertical: false)
              .accentable()
          }
        }
      }
    }
    .padding(.horizontal, level == .urgent ? 6 : 0)
    .padding(.vertical, level == .urgent ? 5 : 2)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(level == .urgent ? palette.highlightFill(for: .urgent) : Color.clear)
    )
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibility(item))
  }

  private func listRow(_ item: DeadlineItem, level: DeadlineUrgency, spacious: Bool) -> some View {
    HStack(alignment: .center, spacing: 9) {
      Capsule()
        .fill(palette.barColor(for: item, urgency: level))
        .frame(width: 3, height: spacious ? 32 : 24)
        .accentable()
      VStack(alignment: .leading, spacing: spacious ? 3 : 1.5) {
        Text(item.title)
          .font(.system(size: spacious ? 14.5 : 13, weight: .semibold))
          .foregroundColor(.primary)
          .lineLimit(1)
        HStack(spacing: 4) {
          Image(systemName: item.kind == .exam ? "calendar.badge.clock" : "doc.text")
            .font(.system(size: spacious ? 10.5 : 9.5, weight: .medium))
            .foregroundColor(item.kind == .exam ? palette.examColor : .secondary)
          Text(item.course)
            .lineLimit(1)
          Text("·")
            .opacity(0.5)
          Text(label(item, compact: false))
            .lineLimit(1)
            .fixedSize()
        }
        .font(.system(size: spacious ? 11.5 : 10.5))
        .foregroundColor(.secondary)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      remainingBadge(item, level: level, fontSize: spacious ? 12.5 : 11.5)
    }
    .padding(.horizontal, level == .urgent ? 8 : 2)
    .padding(.vertical, spacious ? 7 : (level == .urgent ? 6 : 4))
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      RoundedRectangle(cornerRadius: 11, style: .continuous)
        .fill(level == .urgent ? palette.highlightFill(for: .urgent) : Color.clear)
    )
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibility(item))
  }

  @ViewBuilder
  private func single(_ item: DeadlineItem) -> some View {
    let level = urgency(for: item)
    if family == .systemMedium {
      HStack(alignment: .center, spacing: 14) {
        Capsule()
          .fill(palette.barColor(for: item, urgency: level))
          .frame(width: 3.5)
          .padding(.vertical, 8)
          .accentable()
        details(item, titleSize: 18, secondarySize: 12)
          .frame(maxWidth: .infinity, alignment: .leading)
        VStack(alignment: .trailing, spacing: 2) {
          Text("deadline.widget.remaining")
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(.secondary)
          remainingTime(item, level: level, size: 30, width: 112)
        }
      }
      .padding(.horizontal, 6)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(accessibility(item))
    } else {
      VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 14) {
        HStack(alignment: .top, spacing: 8) {
          Capsule()
            .fill(palette.barColor(for: item, urgency: level))
            .frame(width: 3.5, height: family == .systemSmall ? 34 : 46)
            .accentable()
          details(
            item,
            titleSize: family == .systemSmall ? 15 : 22,
            secondarySize: family == .systemSmall ? 11 : 13
          )
        }
        Spacer(minLength: 0)
        VStack(alignment: .leading, spacing: 2) {
          if family != .systemSmall {
            Text("deadline.widget.remaining")
              .font(.system(size: 12, weight: .medium))
              .foregroundColor(.secondary)
          }
          remainingTime(
            item,
            level: level,
            size: family == .systemSmall ? 26 : 42,
            alignment: .leading
          )
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(accessibility(item))
    }
  }

  private func details(_ item: DeadlineItem, titleSize: CGFloat, secondarySize: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: family == .systemSmall ? 3 : 5) {
      Text(item.title)
        .font(.system(size: titleSize, weight: .bold))
        .foregroundColor(.primary)
        .lineLimit(2)
      HStack(spacing: 4) {
        Image(systemName: item.kind == .exam ? "calendar.badge.clock" : "doc.text")
          .font(.system(size: secondarySize - 1, weight: .medium))
          .foregroundColor(item.kind == .exam ? palette.examColor : .secondary)
        Text(item.course)
          .lineLimit(1)
      }
      .font(.system(size: secondarySize, weight: .medium))
      .foregroundColor(.secondary)
      Text(label(item, compact: false))
        .font(.system(size: secondarySize))
        .foregroundColor(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }
  }

  @ViewBuilder
  private func remainingBadge(_ item: DeadlineItem, level: DeadlineUrgency, fontSize: CGFloat) -> some View {
    if let hours = DeadlineSnapshot.remainingHours(item, at: entry.date) {
      let text = Text(remainingLabel(hours))
        .font(.system(size: fontSize, weight: level == .normal ? .medium : .semibold, design: .rounded))
        .monospacedDigit()
        .foregroundColor(palette.timeColor(for: level))
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .accentable()
      if level == .normal {
        text
      } else {
        text
          .padding(.horizontal, 8)
          .padding(.vertical, 3)
          .background(Capsule().fill(palette.pillFill(for: level)))
      }
    }
  }

  @ViewBuilder
  private func remainingTime(
    _ item: DeadlineItem,
    level: DeadlineUrgency,
    size: CGFloat,
    width: CGFloat? = nil,
    alignment: Alignment = .trailing
  ) -> some View {
    if let hours = DeadlineSnapshot.remainingHours(item, at: entry.date) {
      Text(remainingLabel(hours))
        .font(.system(size: size, weight: .bold, design: .rounded))
        .monospacedDigit()
        .foregroundColor(level == .normal ? .primary : palette.timeColor(for: level))
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .frame(width: width, alignment: alignment)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: alignment)
        .accentable()
    }
  }

  private func remainingLabel(_ hours: Int) -> String {
    if hours == 0 { return NSLocalizedString("deadline.widget.dueSoon", comment: "Less than one hour remains") }
    if hours < 24 {
      return String.localizedStringWithFormat(NSLocalizedString("deadline.widget.hours", comment: "Full remaining hours"), hours)
    }
    return String.localizedStringWithFormat(NSLocalizedString("deadline.widget.daysHours", comment: "Full remaining days and hours"), hours / 24, hours % 24)
  }
}

private extension View {
  @ViewBuilder
  func accentable() -> some View {
    if #available(iOS 16.0, macOS 13.0, *) {
      self.widgetAccentable()
    } else {
      self
    }
  }
}

private extension Color {
  static var widgetBackground: Color {
    #if os(macOS)
    Color(NSColor.windowBackgroundColor)
    #else
    Color(uiColor: .systemBackground)
    #endif
  }
}
