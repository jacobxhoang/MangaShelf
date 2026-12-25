//
//  ServersView.swift
//  Tachidoku
//
//  Connected media servers (Komga): one source per server in Browse.
//

import SwiftUI

struct ServersView: View {
    @Environment(AppStore.self) private var store
    @State private var showsAdd = false

    var body: some View {
        List {
            Section {
                if store.settings.servers.isEmpty {
                    Text("No servers yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(store.settings.servers) { account in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account.name.isEmpty ? account.kind.title : account.name)
                            .font(.body.weight(.medium))
                        Text(account.url)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .onDelete { offsets in
                    let accounts = offsets.map { store.settings.servers[$0] }
                    for account in accounts {
                        store.removeServer(account)
                    }
                }
            } header: {
                Text("Connected servers")
            } footer: {
                Text("A connected server appears in Browse like any other source.")
            }

            Section {
                Button {
                    showsAdd = true
                } label: {
                    Label("Add server", systemImage: "plus")
                }
            }
        }
        .navigationTitle("Servers")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsAdd) {
            NavigationStack {
                ServerForm { account in
                    store.addServer(account)
                    showsAdd = false
                }
            }
        }
    }
}

private struct ServerForm: View {
    @Environment(\.dismiss) private var dismiss

    let onSave: (ServerAccount) -> Void
    @State private var account = ServerAccount()

    private var canSave: Bool {
        !account.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Form {
            Section {
                Picker("Type", selection: $account.kind) {
                    ForEach(ServerAccount.Kind.allCases) { kind in
                        Label(kind.title, systemImage: kind.symbol).tag(kind)
                    }
                }
                TextField("Name", text: $account.name)
                    .textInputAutocapitalization(.words)
                TextField("Address", text: $account.url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Server")
            } footer: {
                Text("The address of the server, such as http://box.local:25600.")
            }

            Section("Sign-in") {
                TextField("Username", text: $account.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $account.password)
            }
        }
        .navigationTitle("Add server")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    var saved = account
                    saved.url = saved.url.trimmingCharacters(in: .whitespacesAndNewlines)
                    saved.name = saved.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if saved.name.isEmpty { saved.name = saved.kind.title }
                    onSave(saved)
                    dismiss()
                }
                .disabled(!canSave)
            }
        }
    }
}
