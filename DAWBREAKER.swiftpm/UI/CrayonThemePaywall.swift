// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
import SwiftUI
import StoreKit

/// An optional cosmetic purchase; never interrupts the user's session or locks a project.
struct CrayonThemePaywall: View {
    @ObservedObject private var access = CrayonThemeAccess.shared
    @Environment(\.dismiss) private var dismiss
    let onUnlock: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Crayon Session")
                        .font(.title2.weight(.semibold))
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Close")
                }
                HStack(spacing: 8) {
                    ForEach([Color.red, Color.orange, Color.yellow, Color.green, Color.blue], id: \.self) { shade in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(shade)
                            .frame(height: 12)
                            .rotationEffect(.degrees(-4))
                            .accessibilityHidden(true)
                    }
                }
                Text("A hand-drawn studio, from the arrangement to the plug-ins.")
                    .font(.body)
                Text("Pencil-paper timelines, scribbled waveforms and crayon controls. The same music engine, tools, sounds and plug-ins. MS26 keeps its original face.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("One-time theme purchase. No subscription.")
                    .font(.subheadline.weight(.medium))
                if access.isPreview && !access.isEntitled {
                    Text("Beta preview available. Sandbox purchases are for testing.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Use preview") {
                        onUnlock()
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
                }

                if access.isEntitled {
                    Button("Use Crayon Session") {
                        onUnlock()
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
                } else if let product = access.product {
                    Button {
                        Task { await access.purchase() }
                    } label: {
                        VStack(spacing: 3) {
                            Text("Unlock Crayon Session")
                            Text(product.displayPrice).font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(access.busy)
                } else {
                    Button("Check availability") {
                        Task { await access.loadProduct() }
                    }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                    .disabled(access.loadingProduct || access.busy)
                }
                Button("Restore Purchases") {
                    Task { await access.restore() }
                }
                .frame(minHeight: 44)
                .disabled(access.busy)
                if access.loadingProduct || access.busy {
                    ProgressView()
                        .accessibilityLabel("Checking the App Store")
                }
                if let status = access.status, !access.isEntitled {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .task {
            await access.refreshOwnership()
            await access.loadProduct()
        }
        .onChange(of: access.isEntitled) { owned in
            if owned {
                onUnlock()
                dismiss()
            }
        }
    }
}
