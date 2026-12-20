import DevBarCore
import Testing

@Test func terminalImagePasteUsesAReadableFilePathInsteadOfOnlyImageBytes() {
  #expect(
    DirectPasteDecision.action(for: input(isImage: true, targetIsTerminal: true)) == .imageFilePath)
  #expect(DirectPasteDecision.action(for: input(isImage: true)) == .original)
  #expect(DirectPasteDecision.action(for: input(targetIsTerminal: true)) == .original)
}

@Test func terminalImagePasteKeepsAuthorizationAndTargetGuards() {
  #expect(
    DirectPasteDecision.action(
      for: input(isAuthorized: false, isImage: true, targetIsTerminal: true))
      == .authorizationRequired)
  #expect(
    DirectPasteDecision.action(for: input(currentPID: 2, isImage: true, targetIsTerminal: true))
      == .none)
  #expect(
    DirectPasteDecision.action(for: input(ownPID: 1, isImage: true, targetIsTerminal: true))
      == .none)
}

@Test func changedFrontmostApplicationDoesNotPaste() {
  #expect(DirectPasteDecision.action(for: input(currentPID: 2)) == .none)
  #expect(DirectPasteDecision.action(for: input(currentPID: 2, isAuthorized: false)) == .none)
}

@Test func devBarTargetDoesNotPaste() {
  #expect(DirectPasteDecision.action(for: input(ownPID: 1)) == .none)
  #expect(DirectPasteDecision.action(for: input(ownPID: 1, isAuthorized: false)) == .none)
}

@Test func untrustedAccessibilityRequiresAuthorizationNotice() {
  #expect(DirectPasteDecision.action(for: input(isAuthorized: false)) == .authorizationRequired)
}

@Test func accessibilityPromptIsOnlyRequestedOnceWhileUntrusted() {
  #expect(DirectPastePromptPolicy.shouldRequest(isTrusted: false, wasRequested: false))
  #expect(!DirectPastePromptPolicy.shouldRequest(isTrusted: false, wasRequested: true))
  #expect(!DirectPastePromptPolicy.shouldRequest(isTrusted: true, wasRequested: false))
  #expect(!DirectPastePromptPolicy.shouldRequest(isTrusted: true, wasRequested: true))
}

@Test func filesPasteAsPathsIntoTextField() {
  #expect(
    DirectPasteDecision.action(for: input(isFile: true, focusRole: "AXTextField")) == .filePaths)
}

@Test func filesPasteAsPathsIntoTextArea() {
  #expect(
    DirectPasteDecision.action(for: input(isFile: true, focusRole: "AXTextArea")) == .filePaths)
}

@Test func filesPasteAsPathsIntoSearchField() {
  #expect(
    DirectPasteDecision.action(for: input(isFile: true, focusRole: "AXSearchField")) == .filePaths)
}

@Test func filesPasteOriginalRepresentationIntoFinder() {
  #expect(DirectPasteDecision.action(for: input(isFile: true, targetIsFinder: true)) == .original)
}

@Test func filesPasteOriginalIntoNonTextControlsAndPathsIntoTerminal() {
  #expect(DirectPasteDecision.action(for: input(isFile: true, focusRole: "AXButton")) == .original)
  #expect(DirectPasteDecision.action(for: input(isFile: true, focusRole: "AXWebArea")) == .original)
  #expect(DirectPasteDecision.action(for: input(isFile: true, focusRole: nil)) == .original)
  #expect(
    DirectPasteDecision.action(for: input(isFile: true, focusRole: nil, targetIsTerminal: true))
      == .filePaths)
}

@Test func textAndImageEntriesPasteOriginalRepresentation() {
  #expect(DirectPasteDecision.action(for: input(isFile: false, focusRole: nil)) == .original)
}

private func input(
  capturedPID: Int32? = 1,
  currentPID: Int32? = 1,
  ownPID: Int32 = 99,
  isAuthorized: Bool = true,
  isFile: Bool = false,
  focusRole: String? = nil,
  targetIsFinder: Bool = false,
  isImage: Bool = false,
  targetIsTerminal: Bool = false
) -> DirectPasteInput {
  DirectPasteInput(
    capturedPID: capturedPID,
    currentPID: currentPID,
    ownPID: ownPID,
    isAuthorized: isAuthorized,
    selectedItemIsFile: isFile,
    focusedRole: focusRole,
    targetIsFinder: targetIsFinder,
    selectedItemIsImage: isImage,
    targetIsTerminal: targetIsTerminal
  )
}
