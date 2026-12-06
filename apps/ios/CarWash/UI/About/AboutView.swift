import SwiftUI

/// 关于与致谢: version, the car model attribution, open-source licences and the
/// AirFeedback form (意见反馈).
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showFeedback = false

    /// Verbatim English paragraph from apps/web/public/cars/NOTICE.md (licence text; not translated).
    static let carConceptNotice = "\"Car Concept\" by Eric Chadwick, © 2024 Darmstadt Graphics Group GmbH, based on the CC0 \"FREE Concept Car 004\" by Unity Fan, licensed under CC BY 4.0. Source: KhronosGroup/glTF-Sample-Assets. The file is unmodified; the licence plate and steering-wheel emblem are hidden, the tyre-sidewall lettering texture is dropped and the glass is swapped for a wash-aware material at runtime. Khronos logos are trademarks of the Khronos Group, which does not endorse this project."

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent {
                        Text(verbatim: AppInfo.version).monospacedDigit()
                    } label: {
                        Text("版本")
                    }
                } header: {
                    Text(AppName.display)
                } footer: {
                    Text(AppName.tagline)
                }

                Section {
                    Text(verbatim: Self.carConceptNotice)
                        .font(.footnote)
                        .textSelection(.enabled)
                    Link(destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!) {
                        Text(verbatim: "Creative Commons Attribution 4.0 International (CC BY 4.0)")
                    }
                    Link(destination: URL(string: "https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/CarConcept")!) {
                        Text(verbatim: "KhronosGroup/glTF-Sample-Assets")
                    }
                } header: {
                    Text("车辆模型")
                }

                Section {
                    licence(name: "Draco", detail: "© Google LLC · Apache License 2.0", url: "https://www.apache.org/licenses/LICENSE-2.0")
                    licence(name: "meshoptimizer", detail: "© Arseny Kapoulkine · MIT License", url: "https://opensource.org/licenses/MIT")
                } header: {
                    Text("开源许可")
                }

                Section {
                    Button {
                        showFeedback = true
                    } label: {
                        Label("意见反馈", systemImage: "bubble.left.and.text.bubble.right")
                    }
                    .accessibilityIdentifier("feedback")
                }

                Section {
                    MadeWithAirBuild()
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.sheet.ignoresSafeArea())
            .navigationTitle(Text("关于与致谢"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("about-done")
                }
            }
            .sheet(isPresented: $showFeedback) {
                FeedbackView()
                    .preferredColorScheme(.dark)
                    .tint(Palette.accent)
                    .onAppear { Analytics.screen(.feedback) }
            }
        }
        .preferredColorScheme(.dark)
        .tint(Palette.accent)
        .accessibilityIdentifier("about")
    }

    private func licence(name: String, detail: String, url: String) -> some View {
        Link(destination: URL(string: url)!) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).foregroundStyle(Palette.text)
                Text(verbatim: detail).font(.footnote).foregroundStyle(Palette.secondary)
            }
        }
    }
}
