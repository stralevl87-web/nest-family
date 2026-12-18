import SwiftUI

// Expense views are compiled into the iPhone and the standalone Mac demo.
// Keep platform differences here rather than maintaining a second ledger UI.
extension View {
    @ViewBuilder func nestExpenseInlineTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
    @ViewBuilder func nestExpenseDecimalInput() -> some View {
        #if os(iOS)
        self.keyboardType(.decimalPad)
        #else
        self
        #endif
    }
    @ViewBuilder func nestExpenseSearchSubmit() -> some View {
        #if os(iOS)
        self.submitLabel(.search)
        #else
        self
        #endif
    }
    @ViewBuilder func nestExpenseSheetSize() -> some View {
        #if os(macOS)
        self.frame(minWidth: 520, idealWidth: 580, minHeight: 460, idealHeight: 600)
        #else
        self
        #endif
    }
    @ViewBuilder func nestExpenseContentWidth() -> some View {
        #if os(macOS)
        self.frame(maxWidth: 900).frame(maxWidth: .infinity)
        #else
        self
        #endif
    }
    @ViewBuilder func nestExpenseDismissGuard(_ saving: Bool) -> some View {
        #if os(iOS)
        self.interactiveDismissDisabled(saving)
        #else
        self
        #endif
    }
    @ViewBuilder func nestExpenseStatusAccessibility() -> some View {
        #if os(iOS)
        self.accessibilityAddTraits(.updatesFrequently)
        #else
        self
        #endif
    }
}
enum NestExpensePlatform {
    static var toolbarPlacement: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .primaryAction
        #endif
    }
    static var demoLabel: String {
        #if os(macOS)
        "Демо · расходы только на этом Mac"
        #else
        "Демо · расходы только на этом iPhone"
        #endif
    }
}
