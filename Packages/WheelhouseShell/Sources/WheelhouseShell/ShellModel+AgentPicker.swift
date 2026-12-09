import Foundation
import WheelhouseCore
import WheelhouseAgents

/// One row of the new-session picker.
public struct PickerAgent: Identifiable, Equatable, Sendable {
    public var id: AgentID
    public var name: String, path: String
    public var supportsBypass: Bool
    /// What bypass means for this agent, shown next to the bypass button.
    public var bypassNote: String
}

extension ShellModel {
    /// Installed agents Wheelhouse can start, in a fixed order (Claude Code, Codex, Pi; the fake agent in debug builds).
    public var pickerAgents: [PickerAgent] {
        var rows: [PickerAgent] = []
        for id in [AgentID.claude, .codex, .pi] {
            guard let path = installedAgents?[id], let a = AgentRegistry.adapter(for: id) else { continue }
            rows.append(PickerAgent(id: id, name: a.displayName, path: path, supportsBypass: a.supportsBypass, bypassNote: Self.bypassNote(id)))
        }
        #if DEBUG
        if installedAgents != nil { rows.append(PickerAgent(id: .other, name: "Fake agent (test)", path: "built in", supportsBypass: false, bypassNote: "")) }
        #endif
        return rows
    }
    public var agentsStillLooking: Bool { installedAgents == nil }

    static func bypassNote(_ id: AgentID) -> String {
        switch id {
        case .claude: "Skips all permission prompts"
        case .codex: "Skips approvals and the sandbox"
        default: ""
        }
    }

    /// ⌘T / `+`: ask which agent. Archived projects and unsafe states are handled by `startSession`.
    public func openAgentPicker(firstPrompt: String? = nil) {
        guard manager != nil, viewedArchivedID == nil, newProjectSheet == nil, !hooksSheetOpen, !agentPickerOpen else { return }
        agentPickerOpen = true
        agentPickerPrompt = firstPrompt
        agentPickerPromptProjectID = firstPrompt == nil ? nil : selectedProjectID
    }
    /// Picker choice: close the sheet, start the session. Bypass is only honoured for agents that have it.
    public func chooseAgent(_ id: AgentID, bypass: Bool) {
        if bypass && pickerAgents.first(where: { $0.id == id })?.supportsBypass != true { return }   // never silently downgrade a bypass request
        // a todo's text is only ever typed into a session of the project it was opened for
        let prompt = agentPickerPromptProjectID == selectedProjectID ? agentPickerPrompt : nil
        let throwawayRepo = agentPickerThrowawayRepoID   // closing the sheet resets it
        agentPickerOpen = false
        if let throwawayRepo { startThrowawaySession(repoID: throwawayRepo, agent: id, mode: bypass ? .bypassPermissions : .normal); return }
        startSession(agent: id, mode: bypass ? .bypassPermissions : .normal, prompt: prompt)
    }
}
