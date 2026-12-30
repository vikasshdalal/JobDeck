import SwiftUI

struct TopicTest: Codable {
  let tested, correct, rejected, guards, median, worst: Int
  let missed: [String]
}
struct Factor: Decodable {
  let name: String
  let value: Double
}
struct Scorecard: Decodable, Identifiable {
  struct Outcome: Decodable {
    let label: String
    let actual, predicted, hit: Int
    let recall, precision, f1: Double?
  }
  let name: String
  let total, correct, misses, falseAlerts, risky: Int
  let accuracy, balanced, macro, calibration, loss, brier: Double?
  let classes: [Outcome]
  var id: String { name }
  var review: Outcome? { classes.first { $0.label == "review" } }
}

struct Comparison: View {
  let report: LearningReport
  @State var slot = 0
  @State var choice = "Review priority"
  var account: LearningReport.Account? { report.accounts.first { $0.slot == slot } }
  var scores: [Scorecard] { slot == 0 ? report.comparison : account?.comparison ?? [] }
  func number(_ n: Double?) -> String { n.map { String(format: "%.3f", $0) } ?? "—" }
  var body: some View {
    Panel("Outcome models  /  chronological test") {
      HStack {
        Picker("Sample", selection: $slot) {
          Text("Combined").tag(0)
          ForEach(report.accounts) { a in Text("Account \(a.slot)").tag(a.slot) }
        }.pickerStyle(.segmented).frame(maxWidth: 360)
        Spacer()
        Text("\(scores.first?.total ?? 0) tested").foregroundStyle(steel)
      }
      if let first = scores.first, first.total > 0 {
        let accurate = scores.max { ($0.accuracy ?? 0) < ($1.accuracy ?? 0) }
        let recall = scores.max { ($0.review?.recall ?? 0) < ($1.review?.recall ?? 0) }
        Text(
          "Highest accuracy · \(accurate?.name ?? "—")     /     Most reviews caught · \(first.review?.actual == 0 ? "—" : recall?.name ?? "—")"
        ).foregroundStyle(ice)
        ScrollView(.horizontal) {
          Grid(alignment: .leading, horizontalSpacing: 19, verticalSpacing: 10) {
            GridRow {
              ForEach(
                [
                  "Strategy", "Accuracy", "Balanced", "Macro F1", "Review recall", "Missed",
                  "False alerts", "Log loss",
                ], id: \.self
              ) { Text($0).foregroundStyle(steel) }
            }
            ForEach(scores) { m in
              GridRow {
                Button(m.name) { choice = m.name }.buttonStyle(.plain).foregroundStyle(
                  m.name == choice ? ice : .white)
                Text(pct(m.accuracy))
                Text(pct(m.balanced))
                Text(pct(m.macro))
                Text(pct(m.review?.recall))
                Text("\(m.misses)").foregroundStyle(m.misses > 0 ? gold : mintLight)
                Text("\(m.falseAlerts)")
                Text(number(m.loss))
              }
            }
          }.monospacedDigit().padding(.vertical, 4)
        }
        if let m = scores.first(where: { $0.name == choice }) {
          Divider()
          Picker("Inspect strategy", selection: $choice) {
            ForEach(scores) { Text($0.name).tag($0.name) }
          }.frame(maxWidth: 350)
          Values(items: [
            ("Review precision", pct(m.review?.precision)), ("Brier score", number(m.brier)),
            ("Calibration gap", pct(m.calibration)), ("False verified", String(m.risky)),
          ])
          if let r = m.review {
            Text(
              "\(r.hit) of \(r.actual) reviews detected · \(m.falseAlerts) false alerts · \(m.risky) outcomes incorrectly labeled verified"
            ).foregroundStyle(gold)
          }
          DisclosureGroup("Precision, recall and F1 by outcome") {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
              GridRow {
                ForEach(
                  ["Outcome", "Actual", "Predicted", "Precision", "Recall", "F1"], id: \.self
                ) { Text($0).foregroundStyle(steel) }
              }
              ForEach(m.classes, id: \.label) { r in
                GridRow {
                  Text(r.label.capitalized)
                  Text(String(r.actual))
                  Text(String(r.predicted))
                  Text(pct(r.precision))
                  Text(pct(r.recall))
                  Text(pct(r.f1))
                }
              }
            }.monospacedDigit().padding(8)
          }
        }
      } else {
        Text("Waiting for matched outcomes and a test period.")
      }
      DisclosureGroup("How the rules and weights work") {
        Text(
          "Each account learns separately. Combined totals pool test predictions, so the busier account contributes more. The first 60% starts training. The next 20% tunes the blend and review threshold. The last 20% is scored in outcome order before each update. Repeated runs overlap."
        )
        Text(
          "Frequency uses past totals. Context rules back off to larger groups below five observations. Recent trend discounts past counts by 3% per event. Softmax learns a coefficient for each category and outcome. Lower validation log loss earns more blend weight. Review priority tunes the review threshold for F2, which favors recall. Without three tuning reviews it uses the unchanged blend."
        )
        Text(
          "Balanced accuracy averages recall over observed classes. Macro F1 averages their precision–recall scores. Lower log loss, Brier score and calibration gap are better. Calibration compares confidence in the chosen label with observed correctness in ten bins. A dash means insufficient data."
        )
      }.foregroundStyle(steel)
    }
    Panel("Model weights  /  inputs") {
      ForEach(report.accounts.filter { slot == 0 || slot == $0.slot }) { a in
        Text("Account \(a.slot) · \(a.size) matched · \(a.tuned) tuning · \(a.tested) tested")
          .bold()
        if a.weights.count == 4 {
          Values(items: zip(a.comparison.prefix(4), a.weights).map { ($0.name, pct($1)) })
          Text(
            "Review threshold · " + (a.cutoff.map { pct($0) } ?? "inactive, insufficient examples")
          ).foregroundStyle(gold)
          DisclosureGroup("Learned review coefficients") {
            Text(
              "Largest absolute softmax coefficient per input group. Magnitude reflects the fitted model, not causation."
            ).foregroundStyle(steel)
            ForEach(a.influence.sorted { $0.value > $1.value }, id: \.name) { f in
              HStack {
                Text(f.name).frame(width: 155, alignment: .leading)
                ProgressView(value: f.value, total: max(0.001, a.influence.map(\.value).max() ?? 1))
                  .tint(ice)
                Text(number(f.value)).monospacedDigit()
              }
            }
          }
        }
      }
    }
  }
}

struct RoutingPanel: View {
  @ObservedObject var agent: LocalAgent
  let report: LearningReport
  var body: some View {
    Panel("Dashboard intelligence") {
      Values(items: [
        ("Next event", pct(report.actionTop)), ("Top three", pct(report.actionThree)),
        ("Frequency baseline", pct(report.actionBaseline)),
        ("Events tested", String(report.actionTests)),
      ])
      Text(
        "After five transitions from an event, each new action tests the previous forecast. Background checks are included."
      ).foregroundStyle(steel)
      Divider()
      HStack {
        Text("Local question routing").bold()
        Spacer()
        Button(agent.testing ? "Testing…" : "Test routing locally") {
          Task { await agent.benchmark() }
        }.disabled(agent.testing || agent.reasoning).buttonStyle(ControlStyle(tint: ice))
      }
      Text(
        "20 built-in questions check dashboard topics and out-of-scope requests. The test runs on this Mac and may delay other local questions."
      ).foregroundStyle(steel)
      if let t = agent.test {
        Values(items: [
          ("Correct", "\(t.correct)/\(t.tested)"),
          ("Rejected correctly", "\(t.rejected)/\(t.guards)"), ("Median", "\(t.median) ms"),
          ("Slowest", "\(t.worst) ms"),
        ])
        if !t.missed.isEmpty {
          Text("Expected → predicted   " + t.missed.joined(separator: "  ·  ")).foregroundStyle(
            gold)
        }
      }
      if !report.routes.isEmpty {
        DisclosureGroup("Feedback by topic") {
          ForEach(report.routes.keys.sorted(), id: \.self) { key in
            Text(
              "\(key.capitalized) · \(report.routes[key]?["helpful"] ?? 0) helpful · \(report.routes[key]?["missed"] ?? 0) missed"
            )
          }
        }
      }
    }
  }
}
