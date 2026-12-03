import AppKit
import Foundation
import HarkCore

/// Code groups: categories that codes are filed under (one group per code).
extension ProjectModel {

    func group(_ id: UUID) -> CodeGroup? { groups.first { $0.id == id } }

    /// Codes in a group, or the ungrouped codes when `groupID` is nil, in codebook order.
    func codes(inGroup groupID: UUID?) -> [Code] {
        codes.filter { $0.groupID == groupID }
    }

    /// Codebook order: each group's codes, then the ungrouped codes (as in the sidebar).
    var codesInBookOrder: [Code] {
        groups.flatMap { codes(inGroup: $0.id) } + codes(inGroup: nil)
    }

    /// Quotations carrying at least one of the group's codes.
    func quotations(inGroup groupID: UUID) -> [Quotation] {
        let ids = Set(codes(inGroup: groupID).map(\.id))
        return quotations.filter { q in q.codeIDs.contains(where: ids.contains) }
    }

    func count(ofGroup groupID: UUID, in docID: UUID? = nil) -> Int {
        quotations(inGroup: groupID).filter { docID == nil || $0.documentID == docID }.count
    }

    @discardableResult
    func createGroup(named name: String, with codeIDs: [UUID] = []) -> CodeGroup {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = groups.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            move(codes: codeIDs, to: existing.id)
            return existing
        }
        checkpoint("New Group")
        let g = CodeGroup(name: trimmed.isEmpty ? uniqueGroupName("New Group") : trimmed)
        groups.append(g)
        for i in codes.indices where codeIDs.contains(codes[i].id) { codes[i].groupID = g.id }
        return g
    }

    /// Sidebar "New Group": creates it (holding `codeID` if given), then asks for a name.
    func newGroupFromSidebar(with codeID: UUID? = nil) {
        let g = createGroup(named: uniqueGroupName("New Group"), with: codeID.map { [$0] } ?? [])
        collapsedGroups.remove(g.id)
        beginRename(.group(g.id))
    }

    private func uniqueGroupName(_ base: String) -> String {
        var name = base, n = 2
        while groups.contains(where: { $0.name == name }) { name = "\(base) \(n)"; n += 1 }
        return name
    }

    /// Files codes under a group, or takes them out of their group when `groupID` is nil.
    func move(codes codeIDs: [UUID], to groupID: UUID?) {
        let targets = codes.indices.filter { codeIDs.contains(codes[$0].id) && codes[$0].groupID != groupID }
        guard !targets.isEmpty, groupID.map({ group($0) != nil }) ?? true else { return }
        checkpoint(groupID == nil ? "Remove from Group" : "Move to Group")
        for i in targets { codes[i].groupID = groupID }
        if let groupID { collapsedGroups.remove(groupID) }
    }

    func setGroupMemo(_ memo: String, for groupID: UUID) {
        guard let i = groups.firstIndex(where: { $0.id == groupID }), groups[i].memo != memo else { return }
        typingCheckpoint("groupmemo-\(groupID)", "Edit Group Description")
        groups[i].memo = memo
    }

    /// Deletes the group only; its codes and quotations stay, ungrouped.
    func deleteGroup(_ groupID: UUID) {
        guard group(groupID) != nil else { return }
        checkpoint("Delete Group")
        groups.removeAll { $0.id == groupID }
        for i in codes.indices where codes[i].groupID == groupID { codes[i].groupID = nil }
        collapsedGroups.remove(groupID)
        if pickerGroupID == groupID { pickerGroupID = nil }
        if selection == .group(groupID) { selection = .overview }
    }

    func moveGroups(from source: IndexSet, to destination: Int) {
        checkpoint("Reorder Groups")
        groups.move(fromOffsets: source, toOffset: destination)
    }

    func toggleCollapsed(_ groupID: UUID) {
        if collapsedGroups.contains(groupID) { collapsedGroups.remove(groupID) } else { collapsedGroups.insert(groupID) }
    }
}
