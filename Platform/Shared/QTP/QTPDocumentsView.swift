//
// Copyright © 2026 QTP contributors. All rights reserved.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//
// QTP modification: added for .qtp pack import in this UTM fork.
// Based on UTM (Apache-2.0); not endorsed by the UTM project.
//

import SwiftUI

/// QTP sheet: packs and OS images found in the app Documents
/// folder. No file picker — copy files in with the Files app
/// (On My iPhone -> this app), then Refresh.
struct QTPDocumentsView: View {
    @EnvironmentObject private var data: UTMData
    @Environment(\.dismiss) private var dismiss

    @State private var packs: [QTPDocumentItem] = []
    @State private var images: [QTPDocumentItem] = []
    @State private var selectedPack: QTPDocumentItem?
    @State private var preview: QTPImportResult?
    @State private var previewError: String?
    @State private var mode: String?
    @State private var targetVM: VMData?
    @State private var statusMessage: String?
    @State private var isWorking = false

    var body: some View {
        NavigationView {
            List {
                Section {
                    Text("Copy .qtp packs and OS images into this app's folder in Files (On My iPhone), then tap Refresh. No file picker is used.")
                        .font(.callout)
                }

                Section(header: Text("QTP packs")) {
                    if packs.isEmpty {
                        Text("No .qtp files in Documents yet.")
                            .foregroundColor(.secondary)
                    }
                    ForEach(packs) { pack in
                        Button {
                            select(pack)
                        } label: {
                            HStack {
                                Label(pack.name, systemImage: "doc.badge.gearshape")
                                Spacer()
                                Text(pack.sizeLabel)
                                    .foregroundColor(.secondary)
                                if selectedPack == pack {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }

                if let previewError {
                    Section(header: Text("Pack problem")) {
                        Text(previewError)
                            .foregroundColor(.red)
                    }
                }

                if let preview {
                    Section(header: Text("Preview")) {
                        Text(preview.title).font(.headline)
                        Text("\(preview.packID) v\(preview.packVersion) - evidence: \(preview.evidenceStatus)")
                            .font(.callout)
                        if preview.evidenceStatus == "unmeasured" {
                            Text("Unmeasured: these values are hypotheses, not proven faster.")
                                .font(.callout)
                                .foregroundColor(.orange)
                        }
                        Text("RAM \(preview.utmConfig.memoryMB) MiB - \(preview.utmConfig.cpuCount) vCPU - JIT cache \(preview.utmConfig.tcgTBSizeMB) MiB - \(preview.utmConfig.tcgThreading) threading")
                            .font(.callout)
                        ForEach(preview.diagnostics, id: \.self) { line in
                            Text(line).font(.callout).foregroundColor(.secondary)
                        }
                        Picker("Apply to VM", selection: $targetVM) {
                            Text("Choose a stopped VM").tag(VMData?.none)
                            ForEach(data.virtualMachines.filter { $0.isLoaded && $0.isModifyAllowed && !$0.hasSuspendState }) { vm in
                                Text(vm.detailsTitleLabel).tag(VMData?.some(vm))
                            }
                        }
                        Button("Apply pack") {
                            apply(preview)
                        }
                        .disabled(targetVM == nil || isWorking)
                    }
                }

                Section(header: Text("OS images")) {
                    if images.isEmpty {
                        Text("No ISO/disk images in Documents yet.")
                            .foregroundColor(.secondary)
                    }
                    ForEach(images) { image in
                        HStack {
                            Label(image.name, systemImage: "opticaldiscdrive")
                            Spacer()
                            Text(image.sizeLabel)
                                .foregroundColor(.secondary)
                            Button("Create VM") {
                                createVM(from: image)
                            }
                            .disabled(isWorking)
                        }
                    }
                }

                if let statusMessage {
                    Section {
                        Text(statusMessage)
                    }
                }
            }
            .navigationTitle("QTP")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Refresh") { refresh() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { refresh() }
        }
    }

    private func refresh() {
        packs = QTPDocuments.packs()
        images = QTPDocuments.osImages()
        if targetVM == nil {
            targetVM = data.selectedVM
        }
    }

    private func select(_ pack: QTPDocumentItem) {
        selectedPack = pack
        preview = nil
        previewError = nil
        statusMessage = nil
        do {
            preview = try QTPDocuments.preview(packAt: pack.url, mode: mode)
        } catch {
            previewError = "\(error)"
        }
    }

    private func apply(_ result: QTPImportResult) {
        guard let targetVM else { return }
        isWorking = true
        Task { @MainActor in
            do {
                let notes = try await QTPDocuments.apply(result, to: targetVM, data: data)
                statusMessage = "Applied \(result.title) to \(targetVM.detailsTitleLabel)."
                    + (notes.isEmpty ? "" : "\n" + notes.joined(separator: "\n"))
            } catch {
                statusMessage = "Apply failed: \(error.localizedDescription)"
            }
            isWorking = false
        }
    }

    private func createVM(from image: QTPDocumentItem) {
        isWorking = true
        Task { @MainActor in
            do {
                let vm = try await QTPDocuments.createVM(fromImage: image, data: data)
                statusMessage = "Created VM \(vm.detailsTitleLabel) from \(image.name)."
                refresh()
            } catch {
                statusMessage = "Create failed: \(error.localizedDescription)"
            }
            isWorking = false
        }
    }
}
