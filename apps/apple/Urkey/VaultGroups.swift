import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// What is asked about a vault: its name, or whether to delete it (ADR 0031).
enum VaultQuestion: Identifiable {
    case new
    case rename(ItemVault)
    case delete(ItemVault)

    var id: String {
        switch self {
        case .new: "new"
        case .rename(let vault): "rename.\(vault.id)"
        case .delete(let vault): "delete.\(vault.id)"
        }
    }
}

/// Choose a vault, make one, and rename or delete the chosen one: the menu of the Mac sidebar and the iPhone title.
struct VaultMenuItems: View {
    @Bindable var vault: VaultModel
    @Binding var question: VaultQuestion?

    var body: some View {
        Picker("Vault", selection: $vault.scope) {
            Text("All vaults").tag(VaultScope.all)
            Text(verbatim: VaultModel.personalName).tag(VaultScope.personal)
            ForEach(vault.vaults) { Text(verbatim: $0.name).tag(VaultScope.vault($0.id)) }
        }
        .pickerStyle(.inline).labelsHidden()
        Divider()
        Button("New vault…", icon: .add) { question = .new }.accessibilityIdentifier("vaults.new")
        if let current = vault.currentVault {
            Button("Rename vault…", icon: .edit) { question = .rename(current) }.accessibilityIdentifier("vaults.rename")
            Button("Delete vault", icon: .delete, role: .destructive) { question = .delete(current) }.accessibilityIdentifier("vaults.delete")
        }
    }
}

/// "Move to vault" in the menus of an item. Nothing until there is a second vault.
struct MoveToVaultMenu: View {
    let vault: VaultModel
    let itemId: String

    var body: some View {
        if !vault.vaults.isEmpty {
            Menu {
                Picker("Move to vault", selection: Binding(
                    get: { vault.vaultId(ofItem: itemId) },
                    set: { target in Task { await vault.move(itemId, toVault: target) } })
                ) { VaultChoices(vaults: vault.vaults) }
                .pickerStyle(.inline).labelsHidden()
            } label: {
                Label("Move to vault", icon: .move)
            }
            .accessibilityIdentifier("item.move")
        }
    }
}

/// Personal and the user's vaults, as choices of a picker.
struct VaultChoices: View {
    let vaults: [ItemVault]

    var body: some View {
        Text(verbatim: VaultModel.personalName).tag(String?.none)
        ForEach(vaults) { Text(verbatim: $0.name).tag(String?.some($0.id)) }
    }
}

extension View {
    /// Shows the name sheet or the delete question.
    func vaultQuestions(_ question: Binding<VaultQuestion?>, vault: VaultModel) -> some View {
        modifier(VaultQuestions(question: question, vault: vault))
    }
}

private struct VaultQuestions: ViewModifier {
    @Binding var question: VaultQuestion?
    let vault: VaultModel

    private var naming: Binding<VaultQuestion?> {
        Binding(get: { if case .delete = question { nil } else { question } }, set: { if $0 == nil { question = nil } })
    }
    private var deleting: ItemVault? { if case .delete(let vault) = question { vault } else { nil } }

    func body(content: Content) -> some View {
        content
            .sheet(item: naming) { asked in
                if case .rename(let current) = asked { VaultNameSheet(vault: vault, renaming: current) }
                else { VaultNameSheet(vault: vault, renaming: nil) }
            }
            .confirmDialog(
                "Delete the vault “\(deleting?.name ?? "")”?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0, deleting != nil { question = nil } }),
                message: Self.message(count: deleting.map { vault.itemCount(inVault: $0.id) } ?? 0),
                confirm: "Delete vault"
            ) { if let id = deleting?.id { Task { await vault.deleteVault(id) } } }
    }

    static func message(count: Int) -> String {
        switch count {
        case 0: "It has no items. You can't undo this."
        case 1: "Its item is kept and moved to Personal. You can't undo this."
        default: "Its \(count) items are kept and moved to Personal. You can't undo this."
        }
    }
}

/// The name of a new vault, or a new name for one.
struct VaultNameSheet: View {
    @Environment(\.dismiss) private var dismiss
    let vault: VaultModel
    let renaming: ItemVault?
    @State private var name: String
    @State private var isSaving = false
    @State private var failed = false
    @FocusState private var focused: Bool

    init(vault: VaultModel, renaming: ItemVault?) {
        self.vault = vault
        self.renaming = renaming
        _name = State(initialValue: renaming?.name ?? "")
    }

    private var action: String { renaming == nil ? "Create vault" : "Rename vault" }
    private var problem: String? { vault.vaultNameProblem(name, id: renaming?.id) }
    private var canSave: Bool { !isSaving && problem == nil && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text(renaming == nil ? "New vault" : "Rename vault").font(.title3.weight(.semibold))
            Text("A vault groups items that belong together, such as Work or Family.").font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder).focused($focused)
                .onSubmit(save)
                .accessibilityIdentifier("vaults.name")
            if let problem {
                Label(problem, icon: .error).font(.footnote).foregroundStyle(Theme.danger)
            } else if failed {
                Label("The vault could not be saved. Try again.", icon: .error).font(.footnote).foregroundStyle(Theme.danger)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action, action: save)
                    .buttonStyle(.borderedProminent).tint(Theme.accent).keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
                    .accessibilityIdentifier("vaults.save")
            }
        }
        .padding(Theme.space6)
        #if os(macOS)
        .frame(width: 380)
        #else
        .presentationDetents([.medium])
        #endif
        .onAppear { focused = true }
    }

    private func save() {
        guard canSave else { return }
        isSaving = true
        Task {
            if await vault.saveVault(id: renaming?.id, name: name) { dismiss() } else { failed = true }
            isSaving = false
        }
    }
}
