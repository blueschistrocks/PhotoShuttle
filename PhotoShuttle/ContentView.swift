import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var model = ShareModel()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("convertToJPEG") private var convertToJPEG = true
    @State private var showingPicker = false

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 6)]

    var body: some View {
        NavigationStack {
            List {
                connectSection
                Section {
                    Toggle("Convert to JPEG", isOn: $convertToJPEG)
                } footer: {
                    Text("JPEG opens on any computer. Turn this off to send the original HEIC files. Applies to photos you add next.")
                }
                photosSection
            }
            .navigationTitle("Photo Shuttle")
            .safeAreaInset(edge: .bottom) { addButton }
        }
        .sheet(isPresented: $showingPicker) {
            PhotoPicker { results in
                showingPicker = false
                Task { await model.add(results, convertToJPEG: convertToJPEG) }
            }
            .ignoresSafeArea()
        }
        .alert("Some items weren't added", isPresented: problemShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.problem ?? "")
        }
        .onAppear {
            model.start()
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { model.start() }
            if phase == .background { model.stop() }
        }
    }

    private var problemShown: Binding<Bool> {
        Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })
    }

    @ViewBuilder
    private var connectSection: some View {
        Section {
            if let webAddress = model.webAddress {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Type this in your computer's browser")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(webAddress)
                        .font(.title3.monospaced().weight(.semibold))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .textSelection(.enabled)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Then enter this code")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(model.code)
                        .font(.largeTitle.monospaced().weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .textSelection(.enabled)
                }
            } else if case .failed(let message) = model.status {
                Text(message)
                Button("Try again") { model.start() }
            } else if model.address == nil {
                Label("Connect this iPhone to the same Wi-Fi as your computer.", systemImage: "wifi.slash")
            } else {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Getting ready")
                }
            }
        } footer: {
            Text("Keep this app open on screen until your downloads finish.")
        }
    }

    @ViewBuilder
    private var photosSection: some View {
        if !model.files.isEmpty {
            Section {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(model.files) { file in
                        FileTile(file: file) { model.remove(file) }
                    }
                }
                Button("Stop sharing all", role: .destructive) { model.removeAll() }
                    .disabled(model.progress != nil)
            } header: {
                Text("Sharing \(model.files.count)")
            } footer: {
                Text("Your photo library isn't changed when you stop sharing.")
            }
        }
    }

    private var addButton: some View {
        Button {
            showingPicker = true
        } label: {
            Group {
                if let progress = model.progress {
                    Text("Adding \(progress.done + 1) of \(progress.total)")
                } else {
                    Label("Add photos", systemImage: "plus")
                }
            }
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .disabled(model.progress != nil)
        .padding()
        .background(.bar)
    }
}

private struct FileTile: View {
    let file: SharedFile
    let onRemove: () -> Void

    var body: some View {
        Color.secondary.opacity(0.15)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = UIImage(data: file.thumbnail) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .bottomLeading) {
                if file.isVideo {
                    Image(systemName: "video.fill")
                        .font(.caption)
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .padding(6)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(file.name)
            .overlay(alignment: .topTrailing) {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.6))
                        .padding(6)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Stop sharing \(file.name)")
            }
    }
}
