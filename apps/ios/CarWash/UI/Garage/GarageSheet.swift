import SwiftUI
import UniformTypeIdentifiers

/// Full-screen garage: one row per car, import with a rights confirmation.
struct GarageSheet: View {
    @Bindable var model: GameSession
    @State private var showImportAlert = false
    @State private var showImporter = false
    @State private var renameTarget: GarageCar?
    @State private var renameText = ""
    @State private var deleteTarget: GarageCar?

    init(model: GameSession) {
        self.model = model
    }

    private var garage: GarageStore { model.garage }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(garage.cars) { car in
                        GarageRow(
                            car: car,
                            isCurrent: car.id == garage.currentID,
                            thumbnail: garage.thumbnail(for: car),
                            onDrive: { model.drive(car) },
                            onFlip: { model.flipCar(car) },
                            onRename: {
                                renameText = car.name
                                renameTarget = car
                            },
                            onDelete: { deleteTarget = car }
                        )
                    }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 16)
            }
            .background(Palette.sheet.ignoresSafeArea())
            .navigationTitle(Text("车库"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Palette.sheet, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { model.isGaragePresented = false }
                        .foregroundStyle(Palette.accent)
                        .accessibilityIdentifier("garage-done")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("＋ 导入") { showImportAlert = true }
                        .foregroundStyle(Palette.accent)
                        .accessibilityIdentifier("garage-import")
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(Palette.accent)
        .overlay(alignment: .top) {
            if let toast = model.toast {
                ToastBanner(toast: toast).padding(.top, 62)
            }
        }
        .alert(Text("导入前确认"), isPresented: $showImportAlert) {
            Button("取消", role: .cancel) {}
            Button("选择文件") { showImporter = true }
        } message: {
            Text("真实车型即使模型免费，外观和标识通常也受保护。请确认你有权使用这个模型。它只保存在这台设备上。")
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: GarageStore.modelTypes.isEmpty ? [.data] : GarageStore.modelTypes) { result in
            switch result {
            case .success(let url):
                model.importCar(from: url)
            case .failure(let error):
                model.showToast(GarageError.saveFailed(error.localizedDescription).localizedDescription, style: .info)
            }
        }
        .alert(Text("车辆名称"), isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField(text: $renameText) { Text("车辆名称") }
                .onChange(of: renameText) { _, value in
                    if value.count > 40 { renameText = String(value.prefix(40)) }
                }
            Button("取消", role: .cancel) { renameTarget = nil }
            Button("好") {
                if let car = renameTarget { garage.rename(car, to: renameText) }
                renameTarget = nil
            }
        }
        .confirmationDialog(Text("从车库删除这台车？模型文件会从这台设备上移除。"), isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let car = deleteTarget { model.deleteCar(car) }
                deleteTarget = nil
            }
            Button("取消", role: .cancel) { deleteTarget = nil }
        }
        .onAppear {
            if model.importAlertRequested {
                model.importAlertRequested = false
                showImportAlert = true
            }
        }
    }
}

private struct GarageRow: View {
    var car: GarageCar
    var isCurrent: Bool
    var thumbnail: UIImage?
    var onDrive: () -> Void
    var onFlip: () -> Void
    var onRename: () -> Void
    var onDelete: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            thumb
            VStack(alignment: .leading, spacing: 2) {
                Text(car.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Text(car.sourceLine)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.accent)
                Text(car.credit)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            HStack(spacing: 6) {
                if isCurrent {
                    Text("工位中")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.accent)
                        .padding(.horizontal, 8)
                } else {
                    Button("开进工位", action: onDrive)
                        .buttonStyle(PrimaryButtonStyle(height: 34, horizontalPadding: 12, fontSize: 13))
                        .accessibilityIdentifier("drive-\(car.id)")
                }
                Button("掉头", action: onFlip)
                    .buttonStyle(SoftButtonStyle(height: 34, horizontalPadding: 12, fontSize: 13))
                    .accessibilityHint(Text("车头方向反了时使用"))
                if !car.isBuiltIn {
                    Menu {
                        Button(action: onRename) { Label("改名", systemImage: "pencil") }
                        Button(role: .destructive, action: onDelete) { Label("删除", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Palette.text)
                            .frame(width: 34, height: 34)
                            .background(Color.white.opacity(0.08), in: Circle())
                    }
                    .accessibilityLabel(Text("更多操作"))
                }
            }
        }
        .padding(8)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isCurrent ? Palette.rowCurrent : Palette.row)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Palette.accent.opacity(isCurrent ? 0.7 : 0), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var thumb: some View {
        ZStack {
            Color(red: 15 / 255, green: 17 / 255, blue: 19 / 255)
            if let thumbnail {
                Image(uiImage: thumbnail).resizable().scaledToFill()
            } else {
                Image(systemName: "car.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(Palette.secondary)
            }
        }
        .frame(width: 128, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }
}
