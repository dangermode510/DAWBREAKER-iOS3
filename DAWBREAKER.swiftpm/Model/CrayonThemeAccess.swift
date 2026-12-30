// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
import Foundation

/// Theme-only entitlement policy, independent of the music engine and persisted preferences.
enum CrayonAccessPolicy {
    static let productID = "com.tabdnger.dawbreaker.theme.crayon"

    static func accepts(verified: Bool, productID: String, nonConsumable: Bool,
                        revoked: Bool, upgraded: Bool) -> Bool {
        verified && productID == Self.productID && nonConsumable && !revoked && !upgraded
    }

    static func preview(debugBuild: Bool, verifiedSandbox: Bool) -> Bool {
        debugBuild || verifiedSandbox
    }

    static func canUse(owned: Bool, preview: Bool) -> Bool { owned || preview }
}

#if canImport(StoreKit) && canImport(Combine)
import StoreKit
import Combine

/// StoreKit is the source of ownership; never infer it from a saved theme selection.
/// All state updates and StoreKit operations are on the main actor.
final class CrayonThemeAccess: ObservableObject {
    static let shared = CrayonThemeAccess()
    static let didChangeNotification = Notification.Name("DAWBREAKER.CrayonThemeAccess.changed")

    private static let developmentPreview: Bool = {
        #if DEBUG
        true
        #else
        false
        #endif
    }()

    @Published private(set) var isEntitled = false
    @Published private(set) var isPreview = CrayonThemeAccess.developmentPreview
    @Published private(set) var canUseCrayon = CrayonThemeAccess.developmentPreview
    @Published private(set) var product: Product?
    @Published private(set) var busy = false
    @Published private(set) var loadingProduct = false
    @Published private(set) var status: String?

    private var listener: Task<Void, Never>?
    private var scanGeneration = 0
    private var pendingGeneration: UInt = 0

    private init() {
        listener = Task { @MainActor [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                await self.receive(result)
            }
        }
        Task { @MainActor [weak self] in
            await self?.refreshOwnership()
            await self?.verifyPreview()
        }
    }

    deinit { listener?.cancel() }

    @MainActor private func updateAccess() {
        let allowed = CrayonAccessPolicy.canUse(owned: isEntitled, preview: isPreview)
        guard allowed != canUseCrayon else { return }
        canUseCrayon = allowed
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    @MainActor private func verifyPreview() async {
        // Only an Apple-verified sandbox app transaction enables the non-DEBUG beta preview.
        // A missing/unverified receipt cannot authorize a production unlock.
        let verifiedSandbox: Bool
        if let result = try? await AppTransaction.shared,
           case .verified(let transaction) = result {
            verifiedSandbox = transaction.environment == .sandbox
        } else {
            verifiedSandbox = false
        }
        isPreview = CrayonAccessPolicy.preview(debugBuild: Self.developmentPreview, verifiedSandbox: verifiedSandbox)
        updateAccess()
    }

    private static func accepts(_ transaction: Transaction) -> Bool {
        CrayonAccessPolicy.accepts(verified: true, productID: transaction.productID,
                                   nonConsumable: transaction.productType == .nonConsumable,
                                   revoked: transaction.revocationDate != nil,
                                   upgraded: transaction.isUpgraded)
    }

    @MainActor func refreshOwnership() async {
        // An older scan must not overwrite a newer transaction update.
        scanGeneration += 1
        let generation = scanGeneration
        var owned = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, Self.accepts(transaction) {
                owned = true
            }
        }
        guard generation == scanGeneration else { return }
        isEntitled = owned
        updateAccess()
    }

    @MainActor private func receive(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let transaction) = result,
              transaction.productID == CrayonAccessPolicy.productID else { return }
        // An explicit revocation locks the theme immediately; currentEntitlements reconciles
        // the overall result (e.g. another valid family-shared transaction).
        scanGeneration += 1
        pendingGeneration &+= 1
        isEntitled = Self.accepts(transaction)
        updateAccess()
        await refreshOwnership()
        await transaction.finish()
    }

    @MainActor func loadProduct() async {
        guard !loadingProduct else { return }
        loadingProduct = true
        defer { loadingProduct = false }
        do {
            product = try await Product.products(for: [CrayonAccessPolicy.productID])
                .first { $0.id == CrayonAccessPolicy.productID && $0.type == .nonConsumable }
            if product == nil {
                status = "The theme is not available for purchase yet."
            }
        } catch {
            product = nil
            status = "The App Store is unavailable. Try again later."
        }
    }

    @MainActor func purchase() async {
        guard !busy, !isEntitled, let product,
              product.id == CrayonAccessPolicy.productID,
              product.type == .nonConsumable else { return }
        busy = true
        status = nil
        let generation = pendingGeneration
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(let result):
                if case .verified(let transaction) = result, Self.accepts(transaction) {
                    await receive(result)
                    status = isEntitled ? nil : "Purchase received. Check Restore Purchases to refresh access."
                } else {
                    status = "The purchase could not be verified. Try Restore Purchases."
                }
            case .pending:
                if generation == pendingGeneration {
                    status = "Waiting for approval. Access updates automatically when approved."
                }
            case .userCancelled:
                break
            @unknown default:
                status = "The purchase did not complete. Try again later."
            }
        } catch {
            status = "The purchase could not be completed. Try again later."
        }
    }

    @MainActor func restore() async {
        guard !busy else { return }
        busy = true
        status = nil
        defer { busy = false }
        do {
            // Never call sync() automatically: Apple may prompt for credentials.
            try await AppStore.sync()
            await refreshOwnership()
            await verifyPreview()
            if !isEntitled { status = "No Crayon Session purchase was found." }
        } catch {
            status = "Could not restore purchases. Check your connection and try again."
        }
    }
}
#endif
